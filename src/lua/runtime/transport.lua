local runtime = sucata._runtime
local C = sucata._net
local traceback = runtime.traceback

local routes = {}
local owners = {}

local transport = { name = "sucata.transport", order = -1500 }

local function dispatch(kind, handle, ...)
  local route = routes[handle]
  if route == nil then
    return
  end
  local owner = owners[handle]
  local ok, err = xpcall(route, traceback, kind, handle, ...)
  if not ok then
    runtime.report("[" .. owner .. "]", err)
  end
end

function transport.tick()
  C.poll(dispatch)
end

sucata.use({ name = "sucata.transport.flush", order = 1500, tick = C.flush })

function transport.route(handle, owner, callback)
  routes[handle] = callback
  owners[handle] = owner
end

function transport.drop(handle)
  routes[handle] = nil
  owners[handle] = nil
end

function transport.stats()
  return C.stats()
end

return transport
