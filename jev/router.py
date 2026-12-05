"""Shared single/multiple-candidate routing with an explicit, honest source label."""
from dataclasses import dataclass
import os

from contract.common import ErrorInfo
from contract.decision import DecisionFailure, DecisionRequest, DecisionResult
from .local import select_local
from .openrouter import JevDecisionClient, MODEL, OpenRouterTransport


@dataclass(frozen=True)
class Selection:
    result: DecisionResult
    decision_source: str
    reason: str
    scores: dict[str, float]


async def choose(request: DecisionRequest, *, mode: str = "local", transport=None) -> Selection:
    if mode not in ("local", "jev"):
        raise ValueError("mode must be local or jev")
    if mode == "local" or len(request.packet.candidates) == 1:
        selected = select_local(request)
        return Selection(selected.result, "local_rules", selected.reason, selected.scores)
    if transport is None:
        key = os.environ.get("OPENROUTER_API_KEY", "")
        if not key or any(c.isspace() for c in key):
            meta = request.packet.meta
            result = DecisionFailure(
                run_id=meta.run_id, request_id=request.request_id, agent_id=meta.agent_id,
                candidate_set_id=meta.candidate_set_id, status="error",
                error=ErrorInfo(code="jev_not_configured", message="Jev 模式未配置有效的 OPENROUTER_API_KEY。"),
            )
            return Selection(result, "jev", "未调用模型；没有自动改用本地策略。", {})
        transport = OpenRouterTransport(key)
    result = await JevDecisionClient(transport).decide(request)
    return Selection(result, "jev", "Jev 从 A 提供的候选中作出选择；最终执行由 Lua 复核。", {})
