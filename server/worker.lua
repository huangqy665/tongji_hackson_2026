-- One interpreter owns the entire game. Each stdin line receives one stdout line.
local kernel = require("main")
local json = require("lib.json")
local unpack_args = table.unpack or unpack
local commands = {
  get_snapshot = kernel.get_snapshot,
  get_agent_view = kernel.get_agent_view,
  set_paused = kernel.set_paused,
  step_tick = kernel.step_tick,
  reset = kernel.reset,
  submit_decree = kernel.submit_decree,
  validate_decree = kernel.validate_decree,
  confirm_decree = kernel.confirm_decree,
  generate_candidates = kernel.generate_candidates,
  apply_decision = kernel.apply_decision,
  begin_decision = kernel.begin_decision,
  end_decision = kernel.end_decision,
  wake_agent = kernel.wake_agent,
  get_events = kernel.get_events,
  get_agent_ledger_page = kernel.get_agent_ledger_page,
  get_decree_registry = kernel.get_decree_registry,
  get_player_report = kernel.get_player_report,
  get_trace = kernel.get_trace,
  credit_positions = kernel.credit_positions,
  credit_candidates = kernel.credit_candidates,
  enqueue_player_command = kernel.enqueue_player_command,
  counter_proposal = kernel.counter_proposal,
  arbitrate_proposal = kernel.arbitrate_proposal,
  active_decrees = function()
    local view = json.decode(kernel.get_agent_view("central_general_office"))
    return json.encode(view.visible_state.active_decrees)
  end
}

local function dispatch(line)
  local req = json.decode(line)
  local command = assert(commands[req.method], "unknown kernel command")
  -- get_agent_view can be pretty-printed. Keep the pipe protocol single-line.
  local result = command(unpack_args(req.args))
  return '{"result":' .. result:gsub("[\r\n]", "") .. '}'
end

io.stdout:setvbuf("no")
for line in io.lines() do
  local ok, response = pcall(dispatch, line)
  if not ok then response = json.encode({ error = tostring(response) }) end
  io.write("GAME ", response, "\n")
  io.flush()
end
