-- One append-only event stream. Cursors count stored events, never display rows.
local V = require('governance.validation')
local M = {}
function M.wake(w, id)
  local a=w.agents[id]
  if a then a.active=true; w.pending_wakeups[id]=true end
end
function M.normalize(w)
  w.event_ids=w.event_ids or {}
  for i=(w.event_indexed or 0)+1,#w.events do
    local e=w.events[i]
    if not e.id or w.event_ids[e.id] then e.id='event_'..i end
    while w.event_ids[e.id] do e.id=e.id..'_'..i end
    w.event_ids[e.id]=true
    e.event_cursor=i; e.tick=e.tick or w.tick; e.date=e.date or w.date
    if not e.receivers then
      e.receivers=e.recipients or (e.receiver and {e.receiver}) or {}
    end
  end
  w.event_indexed=#w.events
end
function M.emit(w, event)
  w.events[#w.events+1]=event
  M.normalize(w)
  for _,id in ipairs(event.receivers or {}) do M.wake(w,id) end
  return event
end
function M.page(w,cursor,limit)
  cursor=tonumber(cursor) or 0; limit=tonumber(limit) or 200
  if cursor~=cursor or cursor<0 or cursor%1~=0 or cursor>#w.events then return {ok=false,reason='invalid_event_cursor'} end
  if limit~=limit then limit=200 end
  limit=math.floor(math.max(1,math.min(1000,limit)))
  M.normalize(w)
  local last=math.min(#w.events,cursor+limit); local events={}
  for i=cursor+1,last do events[#events+1]=V.copy(w.events[i]) end
  return {ok=true,events=events,next_cursor=last,has_more=last<#w.events}
end
return M
