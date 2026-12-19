import base64
import json

from starlette.testclient import TestClient

from skydive_agent.agent.runtime import SkyDiveRuntime
from skydive_agent.api.server import create_app
from skydive_agent.audio.asr import MockASR
from skydive_agent.config import AppConfig, VADConfig
from skydive_agent.context.history_store import HistoryStore
from skydive_agent.llm.client import LLMCallResult


class StubLLM:
    def __init__(self):
        self.last_usage = {}
        self.last_ttft_ms = 4.0

    async def stream_fast_action(self, messages):
        self.last_usage = {"prompt_tokens": 500}
        yield 'click 300 400\ndone "clicked"\n'

    async def reflect_low_thinking(self, messages) -> LLMCallResult:
        return LLMCallResult(
            content=json.dumps({
                "task_completed": True,
                "should_continue": False,
                "next_action_plan": "",
                "reason": "Completed click",
                "confidence": 0.96,
            }),
            reasoning_content="ok",
            elapsed_ms=6.0,
            usage={"prompt_tokens": 600},
        )

    async def aclose(self):
        return None


def test_http_and_websocket_endpoints(tmp_path):
    rt = SkyDiveRuntime(
        AppConfig(vad=VADConfig(backend="energy")),
        llm=StubLLM(),
        asr=MockASR("Open settings"),
        history=HistoryStore(tmp_path, session_id="api-test"),
    )
    app = create_app(runtime=rt)
    with TestClient(app) as client:
        h = client.get("/health")
        assert h.status_code == 200 and h.json()["model"] == "gpt-6.1-terra"
        assert h.json()["dialect"] == "openai"
        assert h.json()["runtime_id"] == "mini-skydive-hatimwen"

        cfg_get = client.get("/v1/config")
        assert cfg_get.status_code == 200 and cfg_get.json()["model"] == "gpt-6.1-terra"
        assert cfg_get.json()["llm"]["api_format"] == "chat_completions"
        assert cfg_get.json()["llm"]["dialect"] == "openai"
        # Flat shorthand (`url`, `model`, `token`, `asr_url`, `asr_model`)
        cfg_flat = client.post(
            "/v1/config",
            json={
                "url": "https://flat.example.com/v1",
                "model": "vision-model-v1",
                "token": "sk-flat-token",
                "api_format": "responses",
                "dialect": "openai",
                "asr_url": "https://asr.example.com/v1/audio/transcriptions",
                "asr_model": "asr-model-v1",
            },
        )
        assert cfg_flat.status_code == 200
        assert cfg_flat.json()["url"] == "https://flat.example.com/v1"
        assert cfg_flat.json()["model"] == "vision-model-v1"
        assert cfg_flat.json()["llm"]["api_format"] == "responses"
        assert cfg_flat.json()["llm"]["dialect"] == "openai"
        assert cfg_flat.json()["has_token"] is True
        assert cfg_flat.json()["asr"]["endpoint"] == "https://asr.example.com/v1/audio/transcriptions"
        # Nested format also works
        cfg_set = client.post(
            "/v1/config",
            json={
                "llm": {"base_url": "https://api.example.com/v1", "model": "vision-model-v2", "api_key": "sk-test"},
                "asr": {"endpoint": "https://asr2.example.com/v1/audio/transcriptions", "model": "asr-model-v2"},
            },
        )
        assert cfg_set.status_code == 200
        assert cfg_set.json()["llm"]["base_url"] == "https://api.example.com/v1"
        assert cfg_set.json()["llm"]["has_api_key"] is True
        assert cfg_set.json()["asr"]["endpoint"] == "https://asr2.example.com/v1/audio/transcriptions"

        img = base64.b64encode(b"\xff\xd8jpeg").decode("ascii")
        assert client.post("/v1/input/frame", json={"image_base64": img, "width": 896, "height": 560}).status_code == 200

        res = client.post("/v1/input/text", json={"text": "Click confirm", "wait": True})
        assert res.status_code == 200
        assert res.json()["status"] == "completed"

        hist = client.get("/v1/history")
        assert hist.status_code == 200 and "FAST_ACTION" in hist.text

        with client.websocket_connect("/v1/stream") as ws:
            assert ws.receive_json()["type"] == "hello"
            ws.send_json({"type": "text", "text": "Continue clicking"})
            types = []
            for _ in range(10):
                ev = ws.receive_json()
                types.append(ev["type"])
                if ev["type"] == "task.completed":
                    break
            assert "action.emit" in types
            assert "reflection.json" in types
            assert "task.completed" in types


def test_independent_llm_and_asr_api_keys(tmp_path, monkeypatch):
    import asyncio
    import httpx
    from skydive_agent.audio.asr import HttpFastASR
    from skydive_agent.llm.client import UnifiedDualModeLLM

    monkeypatch.setenv("SKYDIVE_LLM_API_KEY", "sk-env-llm-initial")
    monkeypatch.setenv("SKYDIVE_ASR_API_KEY", "sk-env-asr-initial")

    cfg = AppConfig(vad=VADConfig(backend="energy"))
    rt = SkyDiveRuntime(
        cfg,
        llm=StubLLM(),
        asr=MockASR("hi"),
        history=HistoryStore(tmp_path, session_id="keys-test"),
    )
    app = create_app(runtime=rt)
    with TestClient(app) as client:
        # Both start independent from their own env vars
        r0 = client.get("/v1/config").json()
        assert r0["llm"]["has_api_key"] is True and r0["asr"]["has_api_key"] is True
        assert rt.cfg.llm.api_key() == "sk-env-llm-initial"
        assert rt.cfg.asr.api_key() == "sk-env-asr-initial"

        # Update ONLY LLM key -> ASR key stays untouched
        r1 = client.post("/v1/config", json={"llm_api_key": "sk-vision-999"}).json()
        assert r1["llm"]["has_api_key"] is True and r1["asr"]["has_api_key"] is True
        assert rt.cfg.llm.api_key() == "sk-vision-999"
        assert rt.cfg.asr.api_key() == "sk-env-asr-initial"

        # Update ONLY ASR key -> LLM key stays untouched
        r2 = client.post("/v1/config", json={"asr_api_key": "sk-asr-777"}).json()
        assert r2["llm"]["has_api_key"] is True and r2["asr"]["has_api_key"] is True
        assert rt.cfg.llm.api_key() == "sk-vision-999"
        assert rt.cfg.asr.api_key() == "sk-asr-777"

        # Verify actual HTTP Authorization headers are completely independent
        seen_headers: dict[str, str | None] = {}

        def handler(request: httpx.Request) -> httpx.Response:
            if request.url.path.endswith("/chat/completions"):
                seen_headers["llm"] = request.headers.get("authorization")
                return httpx.Response(200, json={"choices": [{"message": {"content": '{"task_completed":true,"should_continue":false,"next_action_plan":""}'}}]})
            if request.url.path.endswith("/audio/transcriptions"):
                seen_headers["asr"] = request.headers.get("authorization")
                return httpx.Response(200, json={"text": "hello"})
            return httpx.Response(404)

        async def _verify_headers() -> None:
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as hc:
                llm_c = UnifiedDualModeLLM(rt.cfg.llm, http_client=hc)
                asr_c = HttpFastASR(rt.cfg.asr, http_client=hc)
                await llm_c.reflect_low_thinking([{"role": "user", "content": "ok"}])
                ev = await asr_c.transcribe(b"\x00\x00" * 160, 16000)
                assert ev.text == "hello"

        asyncio.run(_verify_headers())
        assert seen_headers["llm"] == "Bearer sk-vision-999"
        assert seen_headers["asr"] == "Bearer sk-asr-777"

        # Clear ONLY ASR key -> LLM key remains intact, ASR key is cleared even with env var present
        r3 = client.post("/v1/config", json={"asr": {"api_key": ""}}).json()
        assert r3["llm"]["has_api_key"] is True and r3["asr"]["has_api_key"] is False
        assert r3["has_token"] is True and r3["asr_has_token"] is False
        assert rt.cfg.llm.api_key() == "sk-vision-999"
        assert rt.cfg.asr.api_key() is None

        # Clear ONLY LLM key -> both cleared
        r4 = client.post("/v1/config", json={"llm": {"api_key": ""}}).json()
        assert r4["llm"]["has_api_key"] is False and r4["asr"]["has_api_key"] is False
        assert rt.cfg.llm.api_key() is None


def test_api_base_url_change_does_not_reuse_old_key(tmp_path):
    rt = SkyDiveRuntime(
        AppConfig(vad=VADConfig(backend="energy")),
        llm=StubLLM(),
        asr=MockASR("hi"),
        history=HistoryStore(tmp_path, session_id="url-key-test"),
    )
    with TestClient(create_app(runtime=rt)) as client:
        first = client.post("/v1/config", json={
            "url": "https://first.example/v1", "token": "synthetic-old-key",
        })
        assert first.status_code == 200
        assert rt.cfg.llm.api_key() == "synthetic-old-key"

        changed = client.post("/v1/config", json={"url": "https://second.example/v1"})
        assert changed.status_code == 200
        assert changed.json()["has_token"] is False
        assert rt.cfg.llm.api_key() is None

        rt.cfg.asr.api_key_value = "old-asr-key"
        rt.cfg.asr.api_key_cleared = False
        asr_changed = client.post("/v1/config", json={"asr": {"endpoint": "https://new-asr.example/v1/audio/transcriptions"}})
        assert asr_changed.status_code == 200
        assert asr_changed.json()["asr"]["has_api_key"] is False
        assert rt.cfg.asr.api_key() is None


def test_macos_data_paths_use_hatimwen_namespace(monkeypatch, tmp_path):
    from pathlib import Path
    from skydive_agent.config import _default_user_data_dir
    from skydive_agent.audio.asr import default_local_asr_dir
    from skydive_agent.audio.vad import _locate_silero_onnx

    monkeypatch.setattr("skydive_agent.config.sys.platform", "darwin")
    monkeypatch.setattr("skydive_agent.audio.asr.sys.platform", "darwin")
    monkeypatch.delenv("SKYDIVE_SUPPORT_DIR", raising=False)
    support = Path.home() / "Library" / "Application Support" / "MiniSkydive-Hatimwen"
    assert _default_user_data_dir() == support
    assert default_local_asr_dir() == support / "models" / "sensevoice"
    monkeypatch.setenv("SKYDIVE_SUPPORT_DIR", str(tmp_path / "isolated-support"))
    assert _default_user_data_dir() == tmp_path / "isolated-support"
    assert default_local_asr_dir() == tmp_path / "isolated-support" / "models" / "sensevoice"


def test_responses_api_full_synthetic_image_task_dry_run(tmp_path):
    """Exercise HTTP config, real image conversion, streaming, and reflection without a live provider."""
    import asyncio
    import io
    import httpx
    from PIL import Image
    from skydive_agent.llm.client import UnifiedDualModeLLM

    seen = []
    final_json = json.dumps({
        "task_completed": True,
        "should_continue": False,
        "next_action_plan": "",
        "reason": "Synthetic screen checked",
        "confidence": 1.0,
    })

    def provider(request: httpx.Request) -> httpx.Response:
        assert request.headers.get("authorization") == "Bearer synthetic-test-key"
        payload = json.loads(request.content)
        seen.append(payload)
        assert request.url.path == "/v1/responses"
        image_parts = [part for item in payload["input"] for part in item.get("content", []) if part.get("type") == "input_image"]
        assert image_parts and image_parts[0]["image_url"].startswith("data:image/jpeg;base64,")
        if payload["stream"]:
            sse = (
                'data: {"type":"response.output_text.delta","delta":"click 12 18\\n"}\n\n'
                'data: {"type":"response.output_text.delta","delta":"done \\\"checked\\\"\\n"}\n\n'
                'data: {"type":"response.completed","response":{"status":"completed","usage":{"input_tokens":20,"output_tokens":5}}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(200, text=sse, headers={"content-type": "text/event-stream"})
        return httpx.Response(200, json={
            "status": "completed",
            "output": [{"type": "message", "content": [{"type": "output_text", "text": final_json}]}],
            "usage": {"input_tokens": 30, "output_tokens": 12},
        })

    async def run() -> None:
        async with httpx.AsyncClient(transport=httpx.MockTransport(provider)) as model_http:
            cfg = AppConfig(vad=VADConfig(backend="energy"))
            cfg.agent.dry_run = True
            cfg.agent.auto_capture_screen = False
            cfg.agent.proactive_screen_watch = False
            cfg.llm.base_url = "https://mock.provider/v1"
            cfg.llm.api_key_value = "synthetic-test-key"
            llm = UnifiedDualModeLLM(cfg.llm, http_client=model_http)
            rt = SkyDiveRuntime(
                cfg,
                llm=llm,
                asr=MockASR("unused"),
                history=HistoryStore(tmp_path, session_id="responses-integration"),
            )
            app = create_app(runtime=rt)
            async with httpx.AsyncClient(
                transport=httpx.ASGITransport(app=app), base_url="http://test.local"
            ) as api:
                config = await api.post("/v1/config", json={
                    "url": "https://mock.provider/v1",
                    "model": "gpt-6.1-terra",
                    "api_format": "responses",
                    "token": "synthetic-test-key",
                })
                assert config.status_code == 200
                assert config.json()["llm"]["api_format"] == "responses"
                assert "synthetic-test-key" not in config.text

                image = Image.new("RGB", (160, 96), (18, 110, 195))
                output = io.BytesIO()
                image.save(output, format="JPEG", quality=90)
                frame = await api.post("/v1/input/frame", json={
                    "image_base64": base64.b64encode(output.getvalue()).decode(),
                    "width": 160,
                    "height": 96,
                })
                assert frame.status_code == 200
                result = await api.post("/v1/input/text", json={
                    "text": "Check the synthetic blue button",
                    "wait": True,
                })
                assert result.status_code == 200, result.text
                assert result.json()["status"] == "completed", result.text
                assert len(result.json()["steps"]) == 1
                assert result.json()["steps"][0]["actions"][0]["simulated"] is True
                health = await api.get("/health")
                assert health.json()["api_format"] == "responses"
                assert health.json()["dialect"] == "openai"
                assert health.json()["has_frame"] is True
            await rt.aclose()

    asyncio.run(run())
