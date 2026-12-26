# Plano — Networking e Headless no Sucata

Plano para colocar HTTP, conexões de rede e um modo headless (servidor) no core do `sucata-player`, com paridade no `sucata-web`. O objetivo final é dar base para jogos online, até um MMO, sem prender o core a nenhum protocolo de jogo.

## Status (26/12/2026, versão 2.2.0)

`sucata.http` e `sucata.net` são **addons nativos**, como o `sucata.scene`: módulos Lua embutidos, carregados só quando o jogo usa, que dividem a unidade `sucata.transport` (`order = -1500`). O poll roda no `tick` desse addon, e o core não conhece mais a rede. Onde o texto abaixo fala em `poll_network` no `frame_callback`, vale essa decisão.

Feito:
- Player: HTTP, WebSocket (cliente e servidor), `wss://` cliente, UDP com ENet (cliente e servidor), headless.
- CLI: `sucata run --headless` e avisos de `net.listen` e `udp://` no build web.
- Web: `sucata.http` com `fetch` e `sucata.net` com `WebSocket`.
- DevTools: tráfego, conexões e requisições na janela do F1.
- Documentação no `sucata-site` e tipos no `sucata-lua-addon`.
- Testes em `test/net/loopback`, `test/net/server` e `test/net/client`.

Falta:
- `sucata build --server` (hoje basta `headless = true` no manifest ou `--headless` no jogo compilado).
- Fase 5 (addons `netsync`, `rpc`, `rooms`, `msgpack`) e Fase 6.

## Princípios

- **O core faz transporte, addons fazem protocolo.** O core cuida de HTTP, WebSocket e UDP (ENet). Serialização, RPC, salas e sincronização de entidades ficam em addons.
- **Nada bloqueia o frame.** Toda operação de rede é assíncrona. Os resultados entram numa fila no Odin e são entregues ao Lua uma vez por frame, **antes do `tick`**.
- **A mesma API em todo lugar.** Desktop, web e headless expõem `sucata.http` e `sucata.net` com as mesmas funções. O que uma plataforma não suporta dá erro claro, sem quebrar silenciosamente (ex.: UDP no browser).
- **Headless roda o mesmo Lua do cliente.** Servidor e cliente compartilham a lógica do jogo, e o que é só visual vira no-op.
- **Sem dependência que o jogador precise instalar.** Usar o que o Odin já traz (`vendor:curl`, `vendor:ENet`, `core:net`) e gerar libs estáticas nos scripts `install-shared` quando necessário.
- **Os dados da rede são strings Lua.** O que vai e vem pela rede é uma string binária. Como codificar (JSON, msgpack, formato próprio) é decisão do jogo ou de um addon.

## Visão geral

```
                 ┌──────────── sucata-player ────────────┐
Lua (jogo)       │ sucata.http   sucata.net   sucata.server│
                 ├─────────────────────────────────────────┤
Odin (core)      │ net_events (fila) ← poll uma vez/frame  │
                 │  ├─ http:  curl multi                   │
                 │  ├─ ws client: curl websockets          │
                 │  ├─ ws server: core:net TCP + framing   │
                 │  └─ udp: ENet (client e server)         │
                 └─────────────────────────────────────────┘
sucata-web       fetch / WebSocket do browser (sem listen, sem UDP)
```

Ordem no `frame_callback` (e no loop headless):

```
calc_time → audio.update → poll_hot_reload → poll_network (novo) → entrega eventos ao Lua → tick → draw* → late
                                                                            (* só com janela)
```

---

## Fase 0 — Fundação

**Odin (`src/core/network/`)**
- Pacote `network` com uma fila de eventos (`Net_Event { kind, handle, peer, status, data: []u8, error: string }`) alimentada pelos backends e esvaziada uma vez por frame.
- `poll_network()` chamada no `frame_callback` logo depois de `poll_hot_reload`. Ela avança curl multi, ENet e sockets com timeout 0 e depois despacha os eventos para o Lua.
- Handles inteiros estáveis (`u32`) para requisições, conexões, servidores e peers, no mesmo estilo de `textures`/`sprites`. O Lua nunca segura ponteiro.
- Callbacks Lua guardados por referência (`L_ref`) junto do handle e liberados quando a conexão ou requisição termina.
- `shutdown_network()` no `cleanup_callback`, antes do `free` do Lua terminar, fechando conexões de forma limpa.

**Hot reload**
- O estado de rede vive no Odin, então recarregar um módulo não derruba conexões.
- Os callbacks são chamados pela referência guardada. Como o reload faz deep-patch preservando a identidade da tabela, um callback que é método de módulo (`handlers.message`) passa a apontar para o código novo. Documentar que closures anônimas criadas no `init` mantêm o código antigo até reconectar.

**Manifest (`manifest.lua`)**
```lua
network = {
  http_timeout = 30,
  max_message_size = 1048576,
  max_peers = 64,
}
```

**DevTools**
- Novas métricas em `Ffi_Stats`: requisições HTTP em andamento, conexões abertas, bytes enviados e recebidos por segundo, ping médio. Uma aba "Network" no painel F1.

**Dependências de build**
- `vendor:curl`: no Windows já vem estática. No macOS usa a libcurl do sistema (sempre presente). No Linux usa `libcurl.so.4`, presente em praticamente todas as distros. Documentar e, se der problema, avaliar build estática no `install-shared`.
- `vendor:ENet`: no Windows vem estática. No macOS e Linux faz `system:enet`, então o `install-shared/unix.sh` deve compilar a ENet do fonte para `libenet.a` e o build linkar com `-extra-linker-flags:"-L<dir>"`, pra o jogador não precisar instalar nada.
- `core:net` (sockets TCP/UDP do Odin) para o servidor WebSocket.

**Entregável:** fila de eventos e `poll_network` funcionando, com um evento de teste chegando ao Lua.

---

## Fase 1 — HTTP (`sucata.http`)

**Odin**
- `curl multi` com um handle easy por requisição. `curl_multi_perform` e `curl_multi_info_read` dentro de `poll_network`, sem thread extra.
- Suporte a método, URL, headers, body binário, timeout, redirect (limite configurável), cancelamento.
- Resposta: status, headers (tabela), body (string), erro (string ou nil).
- HTTPS verificando certificado por padrão. No Windows, a libcurl estática usa o Schannel; validar que a verificação funciona sem pacote de CA.

**Lua**
```lua
local http = sucata.http

http.get("https://api.exemplo.com/score", function(res)
  if res.error then return end
  print(res.status, res.body)
end)

local id = http.post(url, body, { ["Content-Type"] = "application/json" }, callback)
local id = http.request("PUT", url, body, headers, timeout, callback)
http.cancel(id)
```
- `res = { status, body, headers, error }`. O callback roda antes do `tick` do frame em que a resposta chegou.
- Downloads grandes: `http.download(url, "data://arquivo.bin", callback)` gravando direto no disco via `filesystem`, sem passar o arquivo inteiro pelo Lua.

**sucata-web**
- Implementar com `fetch`. Os mesmos campos em `res`. CORS é limitação do browser e vai na documentação.

**Entregável:** placar online de exemplo (GET e POST de JSON usando o addon `json` do registro).

---

## Fase 2 — Headless

Vem antes dos servidores de rede, porque é onde eles vão rodar.

**Ativação**
- Flag `--headless` no player (`sucata run --headless` na CLI) ou `headless = true` no `manifest.lua`.
- `sucata.is_headless()` para o jogo saber de que lado está.

**Loop**
- Em `core.main()`, se headless: não chama `init_sokol()`. Roda `headless_loop()`:
  - `init` → laço com tick fixo (`server.tick_rate`, padrão 30 Hz) usando `core:time` para medir e dormir o resto do tick → `late` → GC step.
  - Sem `draw`, sem render queue, sem postfx, sem microui.
- `delta` do `sucata.time` continua funcionando (é o tempo real do tick, com `time_scale`).

**O que vira no-op**
- `sucata.graphic.*` de desenho, `sucata.ui.*`, `sucata.audio.*` (tocar/parar), `sucata.window.*`, input e gamepad (sempre "nada pressionado").
- Carregamento de textura e fonte devolve handle válido sem decodificar nem subir pra GPU, pra código compartilhado não quebrar.
- Em modo debug, um aviso único por namespace ("graphic chamado em headless") pra ajudar a achar código que deveria ser só do cliente.

**Processo**
- SIGINT e SIGTERM (e Ctrl+C no Windows) disparam encerramento limpo: roda o `free` do Lua (pra salvar estado), fecha conexões e sai.
- Logs no stdout/stderr, com timestamp. Erros de Lua não derrubam o servidor: são reportados e o tick seguinte continua.
- Hot reload funciona igual em dev.

**Manifest**
```lua
server = {
  tick_rate = 30,
}
```

**sucata-cli**
- `sucata run --headless`.
- `sucata build --server`: gera o binário headless (sem assets visuais se der pra filtrar, ou com todos, numa primeira versão) em `build/<so>-server`. Linux é o alvo principal.
- `sucata init` com template opcional de cliente + servidor.

**sucata-web:** não se aplica. `is_headless()` sempre devolve `false`.

**Entregável:** o mesmo projeto rodando com janela e em headless, com o `tick` imprimindo no terminal.

---

## Fase 3 — Cliente WebSocket (`sucata.net`)

**Odin**
- Cliente WebSocket usando o suporte nativo da libcurl (`curl_websockets`: `CURLOPT_CONNECT_ONLY = 2`, `curl_ws_send`, `curl_ws_recv` não bloqueante), avançado em `poll_network`.
- `ws://` e `wss://`, mensagens texto e binárias, ping/pong automático, close com código e motivo.
- Reconexão fica a cargo do jogo ou de um addon, não do core.

**Lua**
```lua
local net = sucata.net

local conn = net.connect("wss://jogo.exemplo.com/ws", {
  connect = function(conn) end,
  message = function(conn, data) end,
  disconnect = function(conn, reason) end,
})

net.send(conn, data)
net.close(conn)
net.state(conn)    -- "connecting", "open", "closed"
```

**sucata-web**
- `WebSocket` do browser, os mesmos callbacks. Lembrar que página em HTTPS só conecta em `wss://`.

**Entregável:** chat simples conectando num servidor WebSocket qualquer (ex.: um echo server) no desktop e no web.

---

## Fase 4 — Servidores (WebSocket e UDP)

**Servidor WebSocket (`net.listen("ws", ...)`)**
- Implementação própria sobre `core:net`: socket TCP não bloqueante, handshake HTTP (`Sec-WebSocket-Accept` = base64(sha1(key + GUID)), usando `core:crypto` e `core:encoding/base64`), framing (texto, binário, ping, pong, close, fragmentação, máscara do cliente), limite de `max_message_size`.
- Sem TLS no core: em produção, o `wss://` termina no nginx (reverse proxy) e repassa `ws://` pro servidor local. Documentar a config do nginx.
- Funciona no headless e também com janela (pra "host" em coop local).

**UDP com ENet (`net.listen("udp", ...)` e `net.connect("udp://host:porta")`)**
- Cliente e servidor via `vendor:ENet`, com canais e envio confiável ou não confiável.
- Só desktop e headless. No web, `connect("udp://...")` dá erro dizendo que o browser não suporta UDP.

**API de servidor**
```lua
local server = net.listen("ws", 7777, {
  connect = function(peer) end,
  message = function(peer, data) end,
  disconnect = function(peer, reason) end,
})

net.send(peer, data, reliable, channel)   -- reliable/channel só valem no UDP
net.broadcast(server, data, reliable, channel)
net.kick(peer, reason)
net.peer_info(peer)      -- address, ping, bytes_in, bytes_out
net.peers(server)        -- lista de peers conectados
net.stop(server)
```
- O cliente UDP usa a mesma API do Fase 3 (`connect`, `send`, `close`), só muda o esquema da URL.
- Um mesmo servidor headless pode ouvir `ws` (jogadores do browser) e `udp` (jogadores desktop) ao mesmo tempo. Os peers dos dois tipos aparecem pro Lua do mesmo jeito.

**Entregável:** servidor headless com WebSocket e UDP, clientes desktop (UDP) e web (WebSocket) conectados no mesmo servidor.

---

## Fase 5 — Exemplo e addons

**Exemplo oficial (`test/net/` e um repo de exemplo)**
- Bonequinhos andando: servidor autoritativo em headless (20–30 Hz), cliente manda input, servidor manda snapshots, cliente interpola os outros jogadores e prediz o próprio movimento.
- Reaproveita sprites que já existem no projeto.

**Addons (registro do site)**
- `msgpack` (ou usar o `json` que já está no registro pra começar).
- `netsync`: snapshots de entidades, interpolação, predição e reconciliação, interest management simples por distância (base pra MMO).
- `rpc`: chamadas nomeadas em cima de `sucata.net`.
- `rooms`: salas e lobby no servidor.

---

## Fase 6 — Futuro (sob demanda)

- **WebTransport ou WebRTC DataChannel** no web, pra ter algo próximo de UDP no browser.
- **Compressão** de mensagens (lz4, que a engine já usa).
- **Steam Networking** via o addon da Steam (relay e NAT punch sem servidor próprio, bom pra coop).
- **Escala de MMO**: múltiplos processos headless por zona, handoff de jogador entre zonas, banco de dados. Isso é arquitetura de servidor, não core; vira guia na documentação.
- **Persistência**: cliente de banco no headless (provavelmente via HTTP pra um serviço separado, ou FFI pra uma lib como SQLite).

---

## Itens transversais

**Documentação (sucata-site)**
- Páginas de referência `sucata.http`, `sucata.net`, `sucata.is_headless` e a seção `network`/`server` do manifest.
- Guia "Jogos online": cliente/servidor, autoridade do servidor, deploy no Linux com nginx (`wss://`), limitações do web (CORS, só WebSocket).
- Tipos no `sucata-lua-addon`.

**Segurança**
- Servidor nunca confia no cliente: o exemplo e o guia mostram validação no servidor.
- Limites por padrão: tamanho máximo de mensagem, máximo de peers, timeout de handshake, fechar conexão com frame inválido.
- HTTPS e `wss://` verificando certificado; sem opção global de desligar verificação (só uma flag explícita por requisição, pra dev local).

**Testes**
- `test/net/`: HTTP contra um servidor local, WebSocket cliente e servidor, ENet cliente e servidor, headless com encerramento por sinal.
- Rodar cliente nos três sistemas e servidor no Linux.

**Versão**
- Fases 0–2 numa release (HTTP + headless). Fases 3–4 na seguinte (WebSocket e UDP). Fase 5 junto com o lançamento dos addons.

---

## Ordem sugerida e tamanho

| Fase | Conteúdo | Esforço |
|---|---|---|
| 0 | Fila de eventos, poll, handles, deps de build, DevTools | pequeno |
| 1 | HTTP (curl multi + fetch no web) | pequeno/médio |
| 2 | Headless (loop, no-ops, sinais, CLI) | médio |
| 3 | Cliente WebSocket (curl + browser) | médio |
| 4 | Servidor WebSocket próprio + ENet | grande |
| 5 | Exemplo e addons | médio |
| 6 | WebTransport, Steam, escala | grande |

## Decisões em aberto

1. API com callbacks por conexão (proposto) ou via `sucata.events` (`events.on("net:message", ...)`)?
2. `http.request` posicional (proposto, igual à 2.0) ou com tabela de opções, já que tem muitos campos opcionais?
3. Headless ativado por flag, por manifest ou pelos dois (proposto: os dois, flag tem prioridade)?
4. `sucata build --server` leva todos os assets ou filtra imagens, sons e fontes?
5. Servidor WebSocket próprio no core (proposto) ou exigir sempre UDP no servidor e um proxy separado para clientes web?
