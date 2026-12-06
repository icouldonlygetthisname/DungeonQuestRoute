local b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local dec = {} for i = 1, 64 do dec[b64:byte(i)] = i - 1 end
function unb64(s)
  local out, bits, n = {}, 0, 0
  for i = 1, #s do local v = dec[s:byte(i)] if v then bits = bits * 64 + v; n = n + 6; if n >= 8 then n = n - 8; local c = math.floor(bits / 2^n); out[#out+1] = string.char(c); bits = bits - c * 2^n end end end
  return table.concat(out)
end
local function float(s, i, len)
  local bytes = { s:byte(i, i + len - 1) }
  local ebits, mbits = (len == 2 and 5 or len == 4 and 8 or 11), (len == 2 and 10 or len == 4 and 23 or 52)
  local v = 0 for _, b in ipairs(bytes) do v = v * 256 + b end
  local sign = v >= 2^(len*8-1) and -1 or 1
  if sign < 0 then v = v - 2^(len*8-1) end
  local e = math.floor(v / 2^mbits); local m = v - e * 2^mbits
  local bias = 2^(ebits-1) - 1
  if e == 0 then return sign * m * 2^(1 - bias - mbits) end
  return sign * (1 + m / 2^mbits) * 2^(e - bias)
end
function cbor(s, i)
  local b = s:byte(i); local major, info = math.floor(b/32), b%32; i = i + 1
  if major == 7 then
    if info == 25 then return float(s, i, 2), i + 2 elseif info == 26 then return float(s, i, 4), i + 4 elseif info == 27 then return float(s, i, 8), i + 8 end
    return ({[20]=false,[21]=true,[22]='nil',[23]='undef'})[info] or '?', i
  end
  local n
  if info < 24 then n = info elseif info == 24 then n = s:byte(i); i = i + 1
  elseif info == 25 then n = s:byte(i)*256 + s:byte(i+1); i = i + 2
  elseif info == 26 then n = ((s:byte(i)*256 + s:byte(i+1))*256 + s:byte(i+2))*256 + s:byte(i+3); i = i + 4
  elseif info == 27 then n = 0 for k = 0, 7 do n = n * 256 + s:byte(i+k) end i = i + 8 end
  if major == 0 then return n, i elseif major == 1 then return -1-n, i
  elseif major == 2 or major == 3 then return s:sub(i, i+n-1), i+n
  elseif major == 4 then local t = {} for k=1,n do t[k], i = cbor(s, i) end return t, i
  elseif major == 5 then local t = {} for _=1,n do local k; k, i = cbor(s, i); t[k], i = cbor(s, i) end return t, i
  elseif major == 6 then return cbor(s, i) end
end
