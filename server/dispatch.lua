local kernel = require("main")
local json = require("lib.json")
local unpack_args = table.unpack or unpack
local commands = {
  get_snapshot = kernel.get_snapshot,
  get_agent_view = kernel.get_agent_view,
  get_governance_network = kernel.get_governance_network,
  get_player_report = kernel.get_player_report,
  get_trace = kernel.get_trace,
  set_paused = kernel.set_paused,
  step_tick = kernel.step_tick,
  reset = kernel.reset,
  submit_decree = kernel.submit_decree,
  confirm_decree = kernel.confirm_decree,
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

return dispatch
