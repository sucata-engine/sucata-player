local transport = sucata.use(require("sucata.transport"), "sucata.transport")
local C = sucata._net

local type, error, tostring = type, error, tostring

local net = { _addon = transport }

local server_of = {}

local function check_handlers(name, handlers)
  if handlers ~= nil and type(handlers) ~= "table" then
    error(name .. ": handlers must be a table with connect, message and disconnect functions", 3)
  end
  return handlers or {}
end

local function call(handlers, key, ...)
  local fn = handlers[key]
  if fn ~= nil then
    fn(...)
  end
end

local function check_handle(name, handle)
  if type(handle) ~= "number" then
    error(name .. ": expected a connection, peer or server handle", 3)
  end
end

local function payload(name, data)
  if type(data) ~= "string" then
    if data == nil then
      error(name .. ": data must be a string", 3)
    end
    data = tostring(data)
  end
  return data
end

function net.connect(url, handlers, channels)
  if type(url) ~= "string" then
    error("net.connect: url must be a string", 2)
  end
  if channels ~= nil and type(channels) ~= "number" then
    error("net.connect: channels must be a number", 2)
  end
  handlers = check_handlers("net.connect", handlers)
  local conn, err = C.connect(url, channels)
  if not conn then
    return nil, err
  end
  transport.route(conn, "sucata.net", function(kind, handle, _, status, data, text, message)
    if kind == "open" then
      call(handlers, "connect", handle)
    elseif kind == "message" then
      call(handlers, "message", handle, data, text)
    elseif kind == "close" then
      transport.drop(handle)
      call(handlers, "disconnect", handle, message, status)
    end
  end)
  return conn
end

function net.listen(kind, port, handlers, channels)
  if type(kind) ~= "string" then
    error("net.listen: kind must be \"ws\" or \"udp\"", 2)
  end
  if type(port) ~= "number" then
    error("net.listen: port must be a number", 2)
  end
  if channels ~= nil and type(channels) ~= "number" then
    error("net.listen: channels must be a number", 2)
  end
  handlers = check_handlers("net.listen", handlers)
  local server, err = C.listen(kind, port, channels)
  if not server then
    return nil, err
  end
  transport.route(server, "sucata.net", function(event, handle, peer, status, data, text, message)
    if event == "open" then
      server_of[peer] = handle
      call(handlers, "connect", peer, handle)
    elseif event == "message" then
      call(handlers, "message", peer, data, text, handle)
    elseif event == "close" then
      server_of[peer] = nil
      call(handlers, "disconnect", peer, message, status, handle)
    end
  end)
  return server
end

function net.send(handle, data, reliable, channel)
  check_handle("net.send", handle)
  return C.send(handle, payload("net.send", data), reliable, channel, false)
end

function net.send_text(handle, text)
  check_handle("net.send_text", handle)
  return C.send(handle, payload("net.send_text", text), true, 0, true)
end

function net.broadcast(server, data, reliable, channel, except)
  check_handle("net.broadcast", server)
  return C.broadcast(server, payload("net.broadcast", data), reliable, channel, false, except)
end

function net.broadcast_text(server, text, except)
  check_handle("net.broadcast_text", server)
  return C.broadcast(server, payload("net.broadcast_text", text), true, 0, true, except)
end

function net.close(handle, reason, code)
  check_handle("net.close", handle)
  if reason ~= nil and type(reason) ~= "string" then
    reason = tostring(reason)
  end
  return C.close(handle, reason, code)
end

function net.stop(server, reason)
  check_handle("net.stop", server)
  local stopped = C.stop(server, reason)
  transport.drop(server)
  return stopped
end

function net.state(handle)
  check_handle("net.state", handle)
  return C.state(handle)
end

function net.info(handle)
  check_handle("net.info", handle)
  return C.info(handle)
end

function net.peers(server)
  check_handle("net.peers", server)
  return C.peers(server)
end

function net.server_of(peer)
  return server_of[peer]
end

function net.stats()
  return C.stats()
end

return net
