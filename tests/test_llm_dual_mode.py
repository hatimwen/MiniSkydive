import asyncio
import json

import httpx
import pytest

from skydive_agent.config import LLMConfig
from skydive_agent.llm.client import UnifiedDualModeLLM


def test_qwen4_and_deepseek_dialects_toggle_thinking_correctly():
    qwen_llm = UnifiedDualModeLLM(LLMConfig(dialect="qwen4", model="Qwen4-35B-A3B"))
    q_fast = qwen_llm.build_fast_action_payload([{"role": "user", "content": "hi"}])
    assert q_fast["stream"] is True
    assert q_fast["chat_template_kwargs"]["enable_thinking"] is False
    assert "thinking" not in q_fast

    q_ref = qwen_llm.build_low_reflect_payload([{"role": "user", "content": "reflect"}])
    assert q_ref["stream"] is False
    assert q_ref["reasoning_effort"] == "low"
    assert q_ref["chat_template_kwargs"]["enable_thinking"] is True
    assert q_ref["response_format"] == {"type": "json_object"}

    ds_llm = UnifiedDualModeLLM(LLMConfig(dialect="deepseek", model="vision-model-fast"))
    d_fast = ds_llm.build_fast_action_payload([{"role": "user", "content": "hi"}])
    assert d_fast["stream"] is True
    assert d_fast["chat_template_kwargs"] == {"enable_thinking": False, "thinking_mode": "chat"}

    d_ref = ds_llm.build_low_reflect_payload([{"role": "user", "content": "reflect"}])
    assert d_ref["stream"] is False
    assert d_ref["temperature"] == 0.2
    assert d_ref["response_format"] == {"type": "json_object"}
    assert d_ref["chat_template_kwargs"] == {
        "enable_thinking": True,
        "thinking_mode": "thinking",
        "reasoning_effort": "low",
    }


def test_generic_openai_chat_format_omits_provider_specific_fields():
    llm = UnifiedDualModeLLM(LLMConfig(dialect="openai", api_format="chat_completions"))
    fast = llm.build_fast_action_payload([{"role": "user", "content": "hello"}])
    reflect = llm.build_low_reflect_payload([{"role": "user", "content": "verify"}])
    assert "chat_template_kwargs" not in fast
    assert "chat_template_kwargs" not in reflect
    assert "reasoning_effort" not in reflect
    assert reflect["response_format"] == {"type": "json_object"}


def test_default_config_uses_generic_openai_chat_dialect():
    cfg = LLMConfig()
    llm = UnifiedDualModeLLM(cfg)
    payload = llm.build_fast_action_payload([{"role": "user", "content": "hello"}])
    assert cfg.dialect == "openai"
    assert "chat_template_kwargs" not in payload


def test_sse_stream_and_low_reflection_mock_transport():
    def handler(req: httpx.Request) -> httpx.Response:
        body = json.loads(req.content.decode())
        if body["stream"]:
            sse = (
                'data: {"choices":[{"delta":{"content":"click 500 500\\n"}}]}\n\n'
                'data: {"choices":[],"usage":{"prompt_tokens":1024,"prompt_tokens_details":{"cached_tokens":900}}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(200, content=sse.encode(), headers={"content-type": "text/event-stream"})
        return httpx.Response(
            200,
            json={
                "choices": [
                    {
                        "message": {
                            "reasoning_content": "Checked screenshot",
                            "content": json.dumps({
                                "task_completed": True,
                                "should_continue": False,
                                "next_action_plan": "",
                                "reason": "ok",
                                "confidence": 0.95,
                            }),
                        }
                    }
                ],
                "usage": {"prompt_tokens": 1400, "prompt_tokens_details": {"cached_tokens": 1024}},
            },
        )

    async def run():
        http = httpx.AsyncClient(transport=httpx.MockTransport(handler))
        llm = UnifiedDualModeLLM(LLMConfig(dialect="qwen4"), http_client=http)
        chunks = [c async for c in llm.stream_fast_action([{"role": "user", "content": "x"}])]
        usage_fast = dict(llm.last_usage)
        ref = await llm.reflect_low_thinking([{"role": "user", "content": "y"}])
        await http.aclose()
        return "".join(chunks), usage_fast, ref

    text, usage_fast, ref = asyncio.run(run())
    assert text == "click 500 500\n"
    assert usage_fast["prompt_tokens_details"]["cached_tokens"] == 900
    assert ref.usage["prompt_tokens_details"]["cached_tokens"] == 1024


def test_fast_stream_raises_on_error_after_partial_action():
    def handler(request: httpx.Request):
        if request.method == "GET":
            return httpx.Response(404)
        sse = (
            'data: {"choices":[{"delta":{"content":"click 100 2"}}]}\n\n'
            'data: {"error":{"message":"upstream failed"}}\n\n'
            'data: [DONE]\n\n'
        )
        return httpx.Response(200, text=sse, headers={"content-type": "text/event-stream"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
            llm = UnifiedDualModeLLM(LLMConfig(), http_client=http)
            stream = llm.stream_fast_action([{"role": "user", "content": "x"}])
            assert await anext(stream) == "click 100 2"
            with pytest.raises(RuntimeError, match="Fast action LLM stream error"):
                await anext(stream)

    asyncio.run(run())


def test_responses_payload_converts_text_and_image_parts_and_normalizes_result():
    llm = UnifiedDualModeLLM(LLMConfig(api_format="responses", model="gpt-6.1-terra"))
    messages = [
        {"role": "system", "content": "Act safely"},
        {"role": "user", "content": [
            {"type": "text", "text": "Inspect this image"},
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,abc"}},
        ]},
    ]
    fast = llm._responses_fast_payload(messages)
    assert llm._endpoint() == "http://127.0.0.1:8000/v1/responses"
    assert "messages" not in fast
    assert fast["input"][1]["content"] == [
        {"type": "input_text", "text": "Inspect this image"},
        {"type": "input_image", "image_url": "data:image/jpeg;base64,abc", "detail": "auto"},
    ]
    with_assistant = llm._responses_input([
        {"role": "assistant", "content": "click 10 20"},
        {"role": "user", "content": "next"},
    ])
    assert with_assistant[0]["content"] == [{"type": "output_text", "text": "click 10 20"}]
    reflect = llm._responses_reflect_payload(messages)
    assert reflect["reasoning"]["effort"] == "low"
    assert reflect["text"]["format"] == {"type": "json_object"}
    content, reasoning = llm._responses_result({"output": [
        {"type": "reasoning", "summary": [{"type": "summary_text", "text": "Checked"}]},
        {"type": "message", "content": [{"type": "output_text", "text": '{"ok":true}'}]},
    ]})
    assert content == '{"ok":true}'
    assert reasoning == "Checked"


def test_responses_stream_and_reflection_mock_transport():
    seen = []

    def handler(req: httpx.Request) -> httpx.Response:
        assert req.url.path == "/v1/responses"
        body = json.loads(req.content.decode())
        seen.append(body)
        if body["stream"]:
            sse = (
                'data: {"type":"response.output_text.delta","delta":"click 400 300\\n"}\n\n'
                'data: {"type":"response.completed","response":{"usage":{"input_tokens":100,"output_tokens":8,"input_tokens_details":{"cached_tokens":40}}}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(200, content=sse.encode(), headers={"content-type": "text/event-stream"})
        return httpx.Response(200, json={
            "output": [{"type": "message", "content": [{"type": "output_text", "text": '{"task_completed":true,"should_continue":false,"next_action_plan":""}'}]}],
            "usage": {"input_tokens": 100, "output_tokens": 12, "input_tokens_details": {"cached_tokens": 40}},
        })

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
            llm = UnifiedDualModeLLM(LLMConfig(api_format="responses", base_url="https://mock.example/v1", api_key_value="test-key"), http_client=http)
            messages = [{"role": "user", "content": [{"type": "text", "text": "Click"}, {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,abc"}}]}]
            chunks = [chunk async for chunk in llm.stream_fast_action(messages)]
            fast_usage = dict(llm.last_usage)
            reflect = await llm.reflect_low_thinking(messages)
            return "".join(chunks), fast_usage, reflect, seen

    action, fast_usage, reflect, requests = asyncio.run(run())
    assert action == "click 400 300\n"
    assert fast_usage["prompt_tokens"] == 100
    assert fast_usage["prompt_tokens_details"]["cached_tokens"] == 40
    assert reflect.content.startswith('{"task_completed":true')
    assert reflect.usage["completion_tokens"] == 12
    assert all("input" in req and "messages" not in req for req in requests)
    assert all(req["input"][0]["content"][1]["type"] == "input_image" for req in requests)


def test_responses_errors_are_reported_and_incomplete_outputs_not_used():
    with pytest.raises(RuntimeError, match="max_output_tokens"):
        UnifiedDualModeLLM._responses_result({
            "status": "incomplete",
            "incomplete_details": {"reason": "max_output_tokens"},
        })


def test_responses_stream_requires_complete_terminal_event():
    def run_stream(sse: str):
        async def handler(request: httpx.Request):
            return httpx.Response(200, text=sse, headers={"content-type": "text/event-stream"})

        async def run():
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
                llm = UnifiedDualModeLLM(LLMConfig(api_format="responses"), http_client=http)
                return [part async for part in llm.stream_fast_action([{"role": "user", "content": "go"}])]

        return asyncio.run(run())

    with pytest.raises(RuntimeError, match="without response.completed"):
        run_stream('data: {"type":"response.output_text.delta","delta":"click 1 2\\n"}\n\n')
    with pytest.raises(RuntimeError, match="incomplete"):
        run_stream(
            'data: {"type":"response.output_text.delta","delta":"click 1 2\\n"}\n\n'
            'data: {"type":"response.incomplete","response":{"status":"incomplete"}}\n\n'
        )
    with pytest.raises(RuntimeError, match="Malformed Responses API stream"):
        run_stream('data: {broken}\n\n')


def test_responses_reflection_payload_omits_optional_summary_auto():
    payload = UnifiedDualModeLLM(LLMConfig(api_format="responses"))._responses_reflect_payload(
        [{"role": "user", "content": "verify"}]
    )
    assert payload["reasoning"] == {"effort": "low"}
