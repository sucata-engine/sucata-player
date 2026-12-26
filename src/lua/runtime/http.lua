local transport = sucata.use(require("sucata.transport"), "sucata.transport")
local C = sucata._net
local resolve_path = sucata._resolve_path

local type, error, tostring = type, error, tostring

local http = { _addon = transport }

local function check_callback(name, callback)
  if callback ~= nil and type(callback) ~= "function" then
    error(name .. ": callback must be a function", 3)
  end
end

local function start(name, method, url, body, headers, timeout, callback, download)
  if type(url) ~= "string" then
    error(name .. ": url must be a string", 3)
  end
  if body ~= nil and type(body) ~= "string" then
    body = tostring(body)
  end
  if headers ~= nil and type(headers) ~= "table" then
    error(name .. ": headers must be a table", 3)
  end
  if timeout ~= nil and type(timeout) ~= "number" then
    error(name .. ": timeout must be a number", 3)
  end
  check_callback(name, callback)
  local id, err = C.http_request(method, url, body, headers, timeout, download)
  if not id then
    if callback then
      callback({ status = 0, ok = false, body = "", headers = {}, error = err })
    end
    return nil, err
  end
  transport.route(id, "sucata.http", function(_, handle, _, status, data, _, message, response_headers)
    transport.drop(handle)
    if callback then
      callback({
        status = status,
        ok = message == nil and status >= 200 and status < 300,
        body = data or "",
        headers = response_headers or {},
        error = message,
      })
    end
  end)
  return id
end

local function split_optional(headers, callback)
  if type(headers) == "function" and callback == nil then
    return nil, headers
  end
  return headers, callback
end

function http.get(url, callback, headers)
  if type(callback) == "table" then
    callback, headers = headers, callback
  end
  return start("http.get", "GET", url, nil, headers, nil, callback)
end

function http.post(url, body, headers, callback)
  headers, callback = split_optional(headers, callback)
  return start("http.post", "POST", url, body, headers, nil, callback)
end

function http.put(url, body, headers, callback)
  headers, callback = split_optional(headers, callback)
  return start("http.put", "PUT", url, body, headers, nil, callback)
end

function http.delete(url, headers, callback)
  headers, callback = split_optional(headers, callback)
  return start("http.delete", "DELETE", url, nil, headers, nil, callback)
end

function http.request(method, url, body, headers, timeout, callback)
  if type(method) ~= "string" then
    error("http.request: method must be a string", 2)
  end
  if type(timeout) == "function" and callback == nil then
    timeout, callback = nil, timeout
  elseif type(headers) == "function" and timeout == nil and callback == nil then
    headers, callback = nil, headers
  end
  return start("http.request", method, url, body, headers, timeout, callback)
end

function http.download(url, path, callback)
  if type(path) ~= "string" then
    error("http.download: path must be a string", 2)
  end
  local target = path:find("://", 1, true) and resolve_path(path) or path
  return start("http.download", "GET", url, nil, nil, nil, callback, target)
end

function http.cancel(id)
  if id == nil then
    return false
  end
  transport.drop(id)
  return C.http_cancel(id)
end

return http
