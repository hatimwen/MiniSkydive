"""Unified OpenAI-compatible Vision LLM client supporting fast chat & low-thinking modes.

Supports two execution modes against the SAME deployed model & shared KV-cache prefix:
1. `stream_fast_action(messages)`:
   - Disables CoT/thinking (`enable_thinking=False`) for sub-second token streaming.
   - Streams content deltas immediately so actions execute line-by-line without waiting for full generation.
2. `reflect_low_thinking(messages)`:
   - Enables thinking at `low` effort (`enable_thinking=True`, `reasoning_effort="low"`).
   - Requests JSON output (`response_format={"type": "json_object"}`) to decide whether to continue and plan the next step.
"""
from __future__ import annotations

import hashlib
import json
import os
import time
import uuid
from dataclasses import dataclass, field
from typing import Any, AsyncIterator, Protocol

import httpx

from ..config import LLMConfig


def _ensure_loopback_no_proxy() -> None:
    """Prevent macOS system proxies (e.g. ClashX/Surge) from intercepting local 127.0.0.1/localhost LLM tunnels."""
    for key in ("NO_PROXY", "no_proxy"):
        cur = os.environ.get(key, "")
        items = [x.strip() for x in cur.split(",") if x.strip()]
        changed = False
        for host in ("127.0.0.1", "localhost", "::1"):
            if host not in items:
                items.append(host)
                changed = True
        if changed:
            os.environ[key] = ",".join(items)


@dataclass
class LLMCallResult:
    content: str
    reasoning_content: str = ""
    elapsed_ms: float = 0.0
    ttft_ms: float | None = None
    usage: dict[str, Any] = field(default_factory=dict)


class DualModeLLM(Protocol):
    last_usage: dict[str, Any]
    last_ttft_ms: float | None

    def stream_fast_action(self, messages: list[dict[str, Any]]) -> AsyncIterator[str]: ...
    async def reflect_low_thinking(self, messages: list[dict[str, Any]]) -> LLMCallResult: ...
    async def aclose(self) -> None: ...


class UnifiedDualModeLLM:
    def __init__(
        self,
        cfg: LLMConfig,
        *,
        http_client: httpx.AsyncClient | None = None,
        session_id: str | None = None,
    ):
        self.cfg = cfg
        self.session_id: str = session_id or f"s_{uuid.uuid4().hex[:16]}"
        _ensure_loopback_no_proxy()
        self._owns_client = http_client is None
        self._client = http_client or httpx.AsyncClient(
            timeout=httpx.Timeout(cfg.timeout_s, connect=10.0),
        )
        self.last_usage: dict[str, Any] = {}
        self.last_ttft_ms: float | None = None
        self._dedup_checked: bool = False
        self._dedup_enabled: bool = False
        self._uploaded_img_keys: set[str] = set()
        self._fallback_active: bool = False

    def for_session(self, session_id: str) -> "UnifiedDualModeLLM":
        """Create a lightweight session-isolated client sharing the underlying HTTP pool."""
        child = UnifiedDualModeLLM(self.cfg, http_client=self._client, session_id=session_id)
        child._dedup_checked = self._dedup_checked
        child._dedup_enabled = self._dedup_enabled
        child._fallback_active = self._fallback_active
        return child

    def _can_fallback(self) -> bool:
        fb_url = (self.cfg.fallback_base_url or "").strip().rstrip("/")
        return bool(fb_url) and not self._fallback_active and fb_url != self.cfg.base_url.rstrip("/")

    def _activate_fallback(self, reason: str) -> bool:
        if not self._can_fallback():
            return False
        fb_url = self.cfg.fallback_base_url.strip().rstrip("/")
        if not fb_url.endswith("/v1"):
            fb_url = f"{fb_url}/v1"
        self.cfg.base_url = fb_url
        if self.cfg.fallback_model:
            self.cfg.model = self.cfg.fallback_model.strip()
        if self.cfg.fallback_api_key_value:
            self.cfg.api_key_value = self.cfg.fallback_api_key_value.strip()
            self.cfg.api_key_cleared = False
        self._fallback_active = True
        self._dedup_checked = True
        self._dedup_enabled = False
        self._uploaded_img_keys.clear()
        print(
            f"[LLM FALLBACK] Primary unreachable ({reason}) -> switched to {self.cfg.base_url} ({self.cfg.model})",
            flush=True,
        )
        return True

    def _base_root(self) -> str:
        b = self.cfg.base_url.rstrip("/")
        return b[:-3] if b.endswith("/v1") else b

    async def _ensure_dedup_probe(self) -> bool:
        if self._dedup_checked:
            return self._dedup_enabled
        self._dedup_checked = True
        try:
            resp = await self._client.get(f"{self._base_root()}/_dedup_health", timeout=1.5)
            if resp.status_code == 200 and resp.json().get("image_dedup") is True:
                self._dedup_enabled = True
                print(f"[LLM] Image-dedup proxy detected at {self._base_root()} (1x upload per frame)", flush=True)
        except Exception:
            self._dedup_enabled = False
        return self._dedup_enabled

    def _compress_images(self, messages: list[dict[str, Any]], *, force_upload_keys: set[str] | None = None) -> tuple[list[dict[str, Any]], list[str]]:
        """Replace previously uploaded base64 screenshots with `cache://<sha256>` references."""
        if not self._dedup_enabled:
            return messages, []
        force = force_upload_keys or set()
        newly_sent: list[str] = []
        out_msgs: list[dict[str, Any]] = []
        for msg in messages:
            content = msg.get("content")
            if not isinstance(content, list):
                out_msgs.append(msg)
                continue
            new_parts: list[Any] = []
            changed = False
            for part in content:
                if isinstance(part, dict) and part.get("type") == "image_url":
                    iu = part.get("image_url")
                    url = iu.get("url") if isinstance(iu, dict) else None
                    if isinstance(url, str) and url.startswith("data:image/"):
                        key = hashlib.sha256(url.encode("ascii")).hexdigest()[:24]
                        changed = True
                        if key in self._uploaded_img_keys and key not in force:
                            new_parts.append({"type": "image_url", "image_url": {"url": f"cache://{key}"}})
                        else:
                            new_parts.append({"type": "image_url", "image_url": {"url": url, "cache_key": key}})
                            newly_sent.append(key)
                        continue
                new_parts.append(part)
            out_msgs.append({**msg, "content": new_parts} if changed else msg)
        return out_msgs, newly_sent

    def _headers(self) -> dict[str, str]:
        headers = {
            "Content-Type": "application/json",
            "X-SkyDive-Session-Id": self.session_id,
        }
        if key := self.cfg.api_key():
            headers["Authorization"] = f"Bearer {key}"
        return headers

    def _endpoint(self) -> str:
        route = "responses" if self.cfg.api_format == "responses" else "chat/completions"
        return f"{self.cfg.base_url.rstrip('/')}/{route}"

    @staticmethod
    def _responses_input(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """Convert the agent's Chat Completions messages to Responses input items."""
        items: list[dict[str, Any]] = []
        for message in messages:
            role = str(message.get("role") or "user")
            text_type = "output_text" if role == "assistant" else "input_text"
            content = message.get("content", "")
            if isinstance(content, str):
                parts: list[dict[str, Any]] = [{"type": text_type, "text": content}]
            elif isinstance(content, list):
                parts = []
                for part in content:
                    if not isinstance(part, dict):
                        continue
                    if part.get("type") in {"text", "input_text"}:
                        parts.append({"type": text_type, "text": str(part.get("text") or "")})
                    elif part.get("type") in {"image_url", "input_image"}:
                        image = part.get("image_url")
                        url = image.get("url") if isinstance(image, dict) else part.get("image_url")
                        if isinstance(url, str) and url:
                            parts.append({"type": "input_image", "image_url": url, "detail": "auto"})
            else:
                parts = [{"type": "input_text", "text": str(content)}]
            if parts:
                items.append({"role": role, "content": parts})
        return items

    def _responses_fast_payload(self, messages: list[dict[str, Any]]) -> dict[str, Any]:
        return {
            "model": self.cfg.model,
            "input": self._responses_input(messages),
            "stream": True,
            "store": False,
            "max_output_tokens": self.cfg.action_max_tokens,
        }

    def _responses_reflect_payload(self, messages: list[dict[str, Any]]) -> dict[str, Any]:
        return {
            "model": self.cfg.model,
            "input": self._responses_input(messages),
            "stream": False,
            "store": False,
            "max_output_tokens": self.cfg.reflect_max_tokens,
            "reasoning": {"effort": self.cfg.reflect_reasoning_effort},
            "text": {"format": {"type": "json_object"}},
        }

    @staticmethod
    def _responses_usage(usage: Any) -> dict[str, Any]:
        if not isinstance(usage, dict):
            return {}
        # Keep the names consumed by SharedKVCacheMemory32K while retaining
        # the provider's original fields for diagnostics.
        normalized = dict(usage)
        if isinstance(usage.get("input_tokens"), int):
            normalized.setdefault("prompt_tokens", usage["input_tokens"])
        if isinstance(usage.get("output_tokens"), int):
            normalized.setdefault("completion_tokens", usage["output_tokens"])
        details = usage.get("input_tokens_details")
        if isinstance(details, dict) and isinstance(details.get("cached_tokens"), int):
            normalized.setdefault("prompt_tokens_details", {"cached_tokens": details["cached_tokens"]})
        return normalized

    @staticmethod
    def _responses_result(data: dict[str, Any]) -> tuple[str, str]:
        status = data.get("status")
        if status in {"failed", "incomplete"}:
            detail = data.get("error") or data.get("incomplete_details") or {}
            code = detail.get("code") if isinstance(detail, dict) else None
            reason = detail.get("reason") if isinstance(detail, dict) else None
            message = detail.get("message") if isinstance(detail, dict) else None
            reason = code or reason or message or status
            raise RuntimeError(f"Responses request {status}: {reason}")
        text_parts: list[str] = []
        reasoning_parts: list[str] = []
        for item in data.get("output") or []:
            if not isinstance(item, dict):
                continue
            item_type = item.get("type")
            for part in item.get("content") or item.get("summary") or []:
                if not isinstance(part, dict):
                    continue
                value = part.get("text")
                if isinstance(value, str):
                    if item_type == "reasoning" or part.get("type") == "reasoning_text":
                        reasoning_parts.append(value)
                    elif part.get("type") in {"output_text", "text"}:
                        text_parts.append(value)
        return str(data.get("output_text") or "".join(text_parts)).strip(), "".join(reasoning_parts).strip()

    def build_fast_action_payload(self, messages: list[dict[str, Any]]) -> dict[str, Any]:
        dialect = self.cfg.dialect.lower()
        template_kwargs: dict[str, Any] = {}
        if dialect in {"deepseek", "qwen4"}:
            template_kwargs["enable_thinking"] = False
        if dialect == "deepseek":
            template_kwargs["thinking_mode"] = "chat"
        payload = {
            "model": self.cfg.model,
            "messages": messages,
            "stream": True,
            "stream_options": {"include_usage": True},
            "max_tokens": self.cfg.action_max_tokens,
            "temperature": 0.1,
        }
        if dialect in {"deepseek", "qwen4"}:
            payload["chat_template_kwargs"] = template_kwargs
        return payload

    def build_low_reflect_payload(self, messages: list[dict[str, Any]]) -> dict[str, Any]:
        dialect = self.cfg.dialect.lower()
        template_kwargs: dict[str, Any] = {}
        if dialect in {"deepseek", "qwen4"}:
            template_kwargs.update({
                "enable_thinking": True,
                "reasoning_effort": self.cfg.reflect_reasoning_effort,
            })
        payload: dict[str, Any] = {
            "model": self.cfg.model,
            "messages": messages,
            "stream": False,
            "temperature": 0.2,
            "max_tokens": self.cfg.reflect_max_tokens,
            "response_format": {"type": "json_object"},
        }
        if dialect in {"deepseek", "qwen4"}:
            payload["chat_template_kwargs"] = template_kwargs
        if dialect == "deepseek":
            template_kwargs["thinking_mode"] = "thinking"
        elif dialect == "qwen4":
            payload["reasoning_effort"] = self.cfg.reflect_reasoning_effort
        return payload

    async def stream_fast_action(self, messages: list[dict[str, Any]]) -> AsyncIterator[str]:
        if self.cfg.api_format != "responses":
            await self._ensure_dedup_probe()
        self.last_usage = {}
        self.last_ttft_ms = None
        t0 = time.perf_counter()

        force_keys: set[str] | None = None
        for attempt in range(3):
            if self.cfg.api_format == "responses":
                wire_msgs, newly_sent = messages, []
                payload = self._responses_fast_payload(wire_msgs)
            else:
                wire_msgs, newly_sent = self._compress_images(messages, force_upload_keys=force_keys)
                payload = self.build_fast_action_payload(wire_msgs)
            yielded_any = False
            saw_terminal_event = False
            event_type: str | None = None
            response_text_chunks: list[str] = []
            try:
                async with self._client.stream("POST", self._endpoint(), headers=self._headers(), json=payload) as resp:
                    if resp.status_code == 409 and attempt == 0:
                        raw_err = await resp.aread()
                        try:
                            missing = set(json.loads(raw_err).get("missing_keys") or [])
                        except Exception:
                            missing = set(self._uploaded_img_keys)
                        self._uploaded_img_keys.difference_update(missing)
                        force_keys = missing or set(self._uploaded_img_keys)
                        continue
                    if resp.status_code in (502, 503, 504) and self._activate_fallback(f"HTTP {resp.status_code}"):
                        force_keys = None
                        continue
                    if resp.status_code >= 400:
                        await resp.aread()
                        raise RuntimeError(f"Fast action LLM HTTP {resp.status_code}")
                    self._uploaded_img_keys.update(newly_sent)
                    async for line in resp.aiter_lines():
                        if not line or not line.startswith("data:"):
                            continue
                        data_str = line[5:].strip()
                        if data_str == "[DONE]":
                            break
                        try:
                            ev = json.loads(data_str)
                        except json.JSONDecodeError as exc:
                            if self.cfg.api_format == "responses":
                                raise RuntimeError("Malformed Responses API stream event") from exc
                            continue
                        if not isinstance(ev, dict):
                            if self.cfg.api_format == "responses":
                                raise RuntimeError("Invalid Responses API stream event")
                            continue
                        if ev.get("error") is not None or ev.get("type") in {"error", "response.failed", "response.refusal.done"}:
                            # Normal stream completion would flush a potentially truncated action.
                            err = ev.get("error") or (ev.get("response") or {}).get("error") or {}
                            code = err.get("code") if isinstance(err, dict) else None
                            raise RuntimeError(f"Fast action LLM stream error{': ' + str(code) if code else ''}")
                        if self.cfg.api_format == "responses":
                            event_type = ev.get("type")
                            if event_type == "response.output_text.delta" and isinstance(ev.get("delta"), str):
                                content = ev["delta"]
                            else:
                                content = None
                            if event_type == "response.completed":
                                saw_terminal_event = True
                                response_obj = ev.get("response") if isinstance(ev.get("response"), dict) else {}
                                if response_obj.get("status") not in {None, "completed"}:
                                    raise RuntimeError("Responses API stream returned a non-completed response")
                                self.last_usage = self._responses_usage(response_obj.get("usage"))
                            elif event_type == "response.refusal.delta":
                                raise RuntimeError("Fast action LLM stream was refused")
                            elif event_type == "response.output_text.delta":
                                pass
                            elif event_type == "response.incomplete":
                                raise RuntimeError("Responses API stream ended incomplete")
                            elif event_type in {"response.queued", "response.in_progress", "response.created"}:
                                continue
                            elif event_type and event_type.startswith("response.") and event_type.endswith(".delta"):
                                raise RuntimeError(f"Unsupported Responses API stream event: {event_type}")
                        else:
                            if isinstance(ev.get("usage"), dict):
                                self.last_usage = ev["usage"]
                            choices = ev.get("choices") or []
                            delta = choices[0].get("delta") or {} if choices else {}
                            content = delta.get("content")
                        if content:
                            if self.cfg.api_format == "responses":
                                response_text_chunks.append(content)
                            else:
                                if self.last_ttft_ms is None:
                                    self.last_ttft_ms = (time.perf_counter() - t0) * 1000.0
                                yielded_any = True
                                yield content
                    if self.cfg.api_format == "responses" and not saw_terminal_event:
                        raise RuntimeError("Responses API stream ended without response.completed")
                    for content in response_text_chunks:
                        if self.last_ttft_ms is None:
                            self.last_ttft_ms = (time.perf_counter() - t0) * 1000.0
                        yielded_any = True
                        yield content
                    break
            except (httpx.ConnectError, httpx.ConnectTimeout, httpx.RemoteProtocolError, httpx.ReadTimeout) as exc:
                if not yielded_any and self._activate_fallback(type(exc).__name__):
                    force_keys = None
                    continue
                raise

    async def reflect_low_thinking(self, messages: list[dict[str, Any]]) -> LLMCallResult:
        if self.cfg.api_format != "responses":
            await self._ensure_dedup_probe()
        t0 = time.perf_counter()
        force_keys: set[str] | None = None
        resp: httpx.Response | None = None
        for attempt in range(3):
            if self.cfg.api_format == "responses":
                wire_msgs, newly_sent = messages, []
                payload = self._responses_reflect_payload(wire_msgs)
            else:
                wire_msgs, newly_sent = self._compress_images(messages, force_upload_keys=force_keys)
                payload = self.build_low_reflect_payload(wire_msgs)
            try:
                resp = await self._client.post(self._endpoint(), headers=self._headers(), json=payload)
            except (httpx.ConnectError, httpx.ConnectTimeout, httpx.RemoteProtocolError, httpx.ReadTimeout) as exc:
                if self._activate_fallback(type(exc).__name__):
                    force_keys = None
                    continue
                raise
            if resp.status_code == 409 and attempt == 0:
                try:
                    missing = set(resp.json().get("missing_keys") or [])
                except Exception:
                    missing = set(self._uploaded_img_keys)
                self._uploaded_img_keys.difference_update(missing)
                force_keys = missing or set(self._uploaded_img_keys)
                continue
            if resp.status_code in (502, 503, 504) and self._activate_fallback(f"HTTP {resp.status_code}"):
                force_keys = None
                continue
            if resp.status_code < 400:
                self._uploaded_img_keys.update(newly_sent)
            break
        assert resp is not None
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        if resp.status_code >= 400:
            raise RuntimeError(f"Reflection LLM HTTP {resp.status_code}")
        data = resp.json()
        if self.cfg.api_format == "responses":
            if not isinstance(data, dict):
                raise RuntimeError("Responses request returned an invalid response")
            usage = self._responses_usage(data.get("usage"))
            content, reasoning = self._responses_result(data)
        else:
            usage = data.get("usage") if isinstance(data.get("usage"), dict) else {}
            choices = data.get("choices") or []
            msg = choices[0].get("message") if choices else {}
            content = (msg.get("content") or "").strip() if isinstance(msg, dict) else ""
            reasoning = (msg.get("reasoning_content") or msg.get("reasoning") or "").strip() if isinstance(msg, dict) else ""
        self.last_usage = usage
        if not content and reasoning:
            # Reasoning hit reflect_max_tokens inside <think>; rescue strict JSON immediately with thinking disabled.
            rescue_msgs = list(wire_msgs) + [
                {
                    "role": "user",
                    "content": (
                        f"[Completed reasoning excerpt]\n{reasoning[-2000:]}\n\n"
                        "Output ONLY the final valid JSON object with exact keys: "
                        "task_completed, should_continue, next_action_plan."
                    ),
                }
            ]
            if self.cfg.api_format == "responses":
                rescue_payload = self._responses_reflect_payload(rescue_msgs)
                rescue_payload["max_output_tokens"] = 512
                rescue_payload.pop("reasoning", None)
            else:
                rescue_payload = self.build_fast_action_payload(rescue_msgs)
                rescue_payload["stream"] = False
                rescue_payload.pop("stream_options", None)
                rescue_payload["max_tokens"] = 512
                rescue_payload["response_format"] = {"type": "json_object"}
            r2 = await self._client.post(self._endpoint(), headers=self._headers(), json=rescue_payload)
            if r2.status_code < 400:
                d2 = r2.json()
                if self.cfg.api_format == "responses":
                    content, _ = self._responses_result(d2)
                else:
                    c2 = d2.get("choices") or []
                    m2 = c2[0].get("message") if c2 else {}
                    content = (m2.get("content") or "").strip() if isinstance(m2, dict) else ""
            elapsed_ms = (time.perf_counter() - t0) * 1000.0
        return LLMCallResult(
            content=content,
            reasoning_content=reasoning,
            elapsed_ms=elapsed_ms,
            usage=usage,
        )

    async def prefill_cache(self, messages: list[dict[str, Any]]) -> float:
        """Warm-up prefill request (max_tokens=1) to populate GPU KV cache after a window rollover.

        For dual-template endpoints where `chat` and `thinking` templates use distinct prefix headers,
        warms BOTH the fast (`chat`) and slow (`thinking/low`) prefix trees so the next fast AND
        slow calls both hit 100% of the rolled-over KV cache immediately.
        """
        import asyncio

        if self.cfg.api_format == "responses":
            return 0.0

        if self.cfg.api_format != "responses":
            await self._ensure_dedup_probe()
        req_msgs = list(messages)
        if not req_msgs or req_msgs[-1].get("role") != "user":
            req_msgs.append({"role": "user", "content": "[PREFILL]"})
        if self.cfg.api_format == "responses":
            newly_sent = []
        else:
            req_msgs, newly_sent = self._compress_images(req_msgs)

        async def _send(payload: dict[str, Any]) -> None:
            resp = await self._client.post(self._endpoint(), headers=self._headers(), json=payload)
            if resp.status_code >= 400:
                raise RuntimeError(f"Prefill HTTP {resp.status_code}: {resp.text[:200]}")

        if self.cfg.api_format == "responses":
            fast_payload = self._responses_fast_payload(req_msgs)
            fast_payload["stream"] = False
            fast_payload["max_output_tokens"] = 1
        else:
            fast_payload = self.build_fast_action_payload(req_msgs)
            fast_payload["stream"] = False
            fast_payload.pop("stream_options", None)
            fast_payload["max_tokens"] = 1

        t0 = time.perf_counter()
        if self.cfg.api_format == "responses":
            await _send(fast_payload)
        elif self.cfg.dialect.lower() == "deepseek":
            slow_payload = self.build_low_reflect_payload(req_msgs)
            slow_payload.pop("response_format", None)
            slow_payload["max_tokens"] = 1
            await asyncio.gather(_send(fast_payload), _send(slow_payload))
        else:
            await _send(fast_payload)
        self._uploaded_img_keys.update(newly_sent)
        return (time.perf_counter() - t0) * 1000.0

    async def detect_max_model_len(self) -> int | None:
        """Query OpenAI-compatible `/v1/models` to read deployed server `max_model_len` (best-effort)."""
        try:
            url = f"{self.cfg.base_url.rstrip('/')}/models"
            resp = await self._client.get(url, headers=self._headers(), timeout=3.0)
            if resp.status_code >= 400:
                return None
            items = resp.json().get("data") or []
            for item in items:
                if isinstance(item, dict) and item.get("id") == self.cfg.model:
                    val = item.get("max_model_len")
                    if isinstance(val, int) and val > 0:
                        return val
            for item in items:
                if isinstance(item, dict) and isinstance(item.get("max_model_len"), int):
                    return int(item["max_model_len"])
        except Exception:
            return None
        return None

    async def release_remote_session(self) -> None:
        """Best-effort cleanup of this session's image-dedup bucket on the remote proxy."""
        if not self._dedup_enabled or not self._uploaded_img_keys:
            return
        try:
            await self._client.delete(
                f"{self._base_root()}/_dedup_session/{self.session_id}",
                headers=self._headers(),
                timeout=2.0,
            )
        except Exception:
            pass
        finally:
            self._uploaded_img_keys.clear()

    async def aclose(self) -> None:
        await self.release_remote_session()
        if self._owns_client:
            await self._client.aclose()
