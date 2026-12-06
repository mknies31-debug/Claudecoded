import test from 'node:test'; import assert from 'node:assert/strict';
import { defineTool, makeGate, RISK } from './gate.mjs';
const reg = {
  drive_read:  defineTool({ name:'drive_read',  risk:RISK.READ, run(){} }),
  drive_write: defineTool({ name:'drive_write', risk:RISK.WRITE_INTERNAL, run(){} }),
  send_text:   defineTool({ name:'send_text',   risk:RISK.COMMIT, run(){} }),
};
test('risk is mandatory at definition', () => assert.throws(() => defineTool({ name:'x', run(){} })));
test('unknown tool fails closed', () => assert.equal(makeGate({registry:reg})({tool:'nope'}).decision,'deny'));
test('read and internal write allowed', () => {
  const g = makeGate({registry:reg});
  assert.equal(g({tool:'drive_read'}).decision,'allow'); assert.equal(g({tool:'drive_write'}).decision,'allow');
});
test('commit tool needs a confirm, then passes only with that exact key', () => {
  const approvals = new Set(); const g = makeGate({registry:reg, approvals});
  assert.equal(g({tool:'send_text',confirmKey:'c1'}).decision,'needs_confirm');
  approvals.add('c1');
  assert.equal(g({tool:'send_text',confirmKey:'c1'}).decision,'allow');
  assert.equal(g({tool:'send_text',confirmKey:'c2'}).decision,'needs_confirm');
});
test('deny list beats an approval', () => {
  const g = makeGate({registry:reg, denyList:['send_text'], approvals:new Set(['c1'])});
  assert.equal(g({tool:'send_text',confirmKey:'c1'}).decision,'deny');
});
test('registry is frozen per tool', () => assert.throws(() => { 'use strict'; reg.drive_read.risk='commit'; }));
