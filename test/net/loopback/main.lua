local net = sucata.net

local TIMEOUT = 20
local BINARY = "bin\0\1\255" .. string.rep("x", 70000)
local TEXT = "olá"

local failures, pending = 0, 0
local waiting = {}

local function check(name, ok, detail)
  if ok then
    print("ok: " .. name)
  else
    failures = failures + 1
    print("FALHA: " .. name .. (detail and " (" .. tostring(detail) .. ")" or ""))
  end
end

local function expect(name)
  waiting[name] = true
  pending = pending + 1
end

local function arrived(name, ok, detail)
  if not waiting[name] then
    check(name .. " chegou fora de hora", false)
    return
  end
  waiting[name] = nil
  pending = pending - 1
  check(name, ok, detail)
end

local function listen(kind, handlers)
  local server, err
  for port = 47811, 47830 do
    server, err = net.listen(kind, port, handlers)
    if server then
      return server, port
    end
  end
  return nil, err
end

local function test(kind)
  local server, port, client
  local text_ok = kind == "ws"
  local names = {
    connected = kind .. ": cliente conecta",
    joined = kind .. ": servidor recebe o peer",
    received = kind .. ": servidor recebe binário",
    echoed = kind .. ": cliente recebe a resposta",
    broadcast = kind .. ": cliente recebe o broadcast",
    left = kind .. ": servidor vê a saída",
    closed = kind .. ": cliente vê o fechamento",
  }
  if text_ok then
    names.text = kind .. ": texto continua texto"
  end

  server, port = listen(kind, {
    connect = function(peer, from)
      arrived(names.joined, from == server and net.server_of(peer) == server and #net.peers(server) == 1)
    end,
    message = function(peer, data, text)
      if text then
        net.send_text(peer, data)
        return
      end
      arrived(names.received, data == BINARY, #data .. " bytes")
      net.send(peer, data)
    end,
    disconnect = function(_, _, _, from)
      arrived(names.left, from == server)
      net.stop(server)
    end,
  })
  check(kind .. ": servidor abre", server ~= nil, port)
  if not server then
    return
  end
  check(kind .. ": estado do servidor", net.state(server) == "listening", net.state(server))

  for _, name in pairs(names) do
    expect(name)
  end

  local err
  client, err = net.connect(kind .. "://127.0.0.1:" .. port, {
    connect = function(conn)
      arrived(names.connected, net.state(conn) == "open" and net.info(conn).port == port)
      net.send(conn, BINARY)
    end,
    message = function(conn, data, text)
      if waiting[names.echoed] then
        arrived(names.echoed, data == BINARY and not text, #data .. " bytes")
        if text_ok then
          net.send_text(conn, TEXT)
        else
          net.broadcast(server, "todos")
        end
      elseif text_ok and waiting[names.text] then
        arrived(names.text, data == TEXT and text, data)
        net.broadcast(server, "todos")
      else
        arrived(names.broadcast, data == "todos", data)
        net.close(conn, "fim")
      end
    end,
    disconnect = function(_, reason)
      arrived(names.closed, not waiting[names.broadcast], reason)
    end,
  })
  check(kind .. ": conexão começa", client ~= nil, err)
end

local elapsed = 0

return {
  init = function()
    check("headless", sucata.is_headless())
    local conn, err = net.connect("http://127.0.0.1")
    check("endereço inválido é recusado", conn == nil and err ~= nil)
    test("ws")
    test("udp")
  end,

  tick = function(dt)
    elapsed = elapsed + dt
    if pending > 0 and elapsed < TIMEOUT then
      return
    end
    for name in pairs(waiting) do
      print("SEM RESPOSTA: " .. name)
    end
    print(string.format("falhas: %d, sem resposta: %d", failures, pending))
    sucata.window.quit()
  end,
}
