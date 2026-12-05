import { randomUUID } from 'node:crypto';
import { RequestError } from './game.mjs';

const canonical = value => Array.isArray(value) ? value.map(canonical) : value && typeof value === 'object'
  ? Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])])) : value;

/** Called inside the host queue: session check, duplicate detection and mutation are atomic. */
export class CommandRegistry {
  constructor() { this.receipts = new Map(); }
  async execute(game, route, data, action) {
    const runId = game.reports.session_id;
    if (data.session_id !== undefined && data.session_id !== runId) throw new RequestError(409, '对局已变更，请刷新后重新操作');
    if (data.command_id !== undefined && (typeof data.command_id !== 'string' || !/^[\w.-]{1,128}$/.test(data.command_id))) {
      throw new RequestError(400, 'command_id 应为 1 至 128 位字母、数字、点、横线或下划线');
    }
    const commandId = data.command_id ?? randomUUID();
    const key = `${runId}:${commandId}`;
    const signature = JSON.stringify(canonical({ route, data }));
    const existing = this.receipts.get(key);
    if (existing) {
      if (existing.signature !== signature) throw new RequestError(409, '同一 command_id 不能用于不同命令');
      return structuredClone(existing.result);
    }
    const result = { ...await action(commandId), command_id: commandId, session_id: game.reports.session_id };
    this.receipts.set(key, { signature, result: structuredClone(result) });
    if (this.receipts.size > 2000) this.receipts.delete(this.receipts.keys().next().value);
    return result;
  }
}
