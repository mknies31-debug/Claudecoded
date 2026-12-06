// Tool registry where RISK IS A PROPERTY OF THE CODE, and a gate in front of every call.
// Pattern sources: Google ADK before_tool_callback (returned value replaces the tool call),
// Claude Agent SDK permission order (deny beats allow; hooks cannot override deny).
export const RISK = { READ: 'read', WRITE_INTERNAL: 'write_internal', COMMIT: 'commit' };

export function defineTool({ name, risk, run, readback }) {
  if (!Object.values(RISK).includes(risk)) throw new Error(`tool ${name}: risk required`);
  return Object.freeze({ name, risk, run, readback });
}

export function makeGate({ registry, denyList = [], approvals }) {
  // returns {decision:'allow'|'deny'|'needs_confirm', reason}
  return function gate(call) {
    const t = registry[call.tool];
    if (!t) return { decision: 'deny', reason: 'unknown tool' };           // fail closed
    if (denyList.includes(call.tool)) return { decision: 'deny', reason: 'deny list' }; // deny beats everything
    if (t.risk === RISK.COMMIT) {
      const ok = approvals?.has(call.confirmKey);                           // human yes, bound to exact call
      return ok ? { decision: 'allow', reason: 'confirmed' }
                : { decision: 'needs_confirm', reason: 'commitment gate' };
    }
    return { decision: 'allow', reason: t.risk };
  };
}
