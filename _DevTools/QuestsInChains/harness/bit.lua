-- harness/bit.lua: a pure-Lua stand-in for WoW's BitLib (the global `bit` of the 3.3.5a client).
-- Plain Lua 5.1 has no bit operations; WoW's do 32-bit integer arithmetic and return unsigned
-- results (bit.bnot(0) == 4294967295). Arguments are truncated towards zero and taken modulo 2^32,
-- so negative numbers work the way they do in the game.
local floor, ceil = math.floor, math.ceil
local select = select

local TWO32 = 4294967296

local function norm(x)
    if type(x) ~= "number" then
        error("bad argument to bit function (number expected, got " .. type(x) .. ")", 3)
    end
    if x >= 0 then x = floor(x) else x = ceil(x) end
    return x % TWO32
end

-- 4-bit tables: an operation on two 32-bit numbers is eight table lookups
local AND, OR, XOR = {}, {}, {}
for a = 0, 15 do
    for b = 0, 15 do
        local r_and, r_or, r_xor, bitv = 0, 0, 0, 1
        local x, y = a, b
        for _ = 1, 4 do
            local xa, yb = x % 2, y % 2
            if xa == 1 and yb == 1 then r_and = r_and + bitv end
            if xa == 1 or yb == 1 then r_or = r_or + bitv end
            if xa ~= yb then r_xor = r_xor + bitv end
            x, y, bitv = (x - xa) / 2, (y - yb) / 2, bitv * 2
        end
        AND[a * 16 + b], OR[a * 16 + b], XOR[a * 16 + b] = r_and, r_or, r_xor
    end
end

local function op2(t, a, b)
    local r, m = 0, 1
    for _ = 1, 8 do
        local na, nb = a % 16, b % 16
        r = r + t[na * 16 + nb] * m
        a, b, m = (a - na) / 16, (b - nb) / 16, m * 16
    end
    return r
end

local function fold(t, name, ...)
    local n = select("#", ...)
    if n == 0 then error("bad argument #1 to '" .. name .. "' (number expected, got no value)", 2) end
    local r = norm((...))
    for i = 2, n do r = op2(t, r, norm((select(i, ...)))) end
    return r
end

local bit = {}

function bit.band(...) return fold(AND, "band", ...) end
function bit.bor(...) return fold(OR, "bor", ...) end
function bit.bxor(...) return fold(XOR, "bxor", ...) end
function bit.bnot(x) return TWO32 - 1 - norm(x) end

function bit.lshift(x, n)
    x, n = norm(x), norm(n)
    if n >= 32 then return 0 end
    return (x * 2 ^ n) % TWO32
end

function bit.rshift(x, n)
    x, n = norm(x), norm(n)
    if n >= 32 then return 0 end
    return floor(x / 2 ^ n)
end

-- arithmetic shift: the sign bit (bit 31) is copied in from the left
function bit.arshift(x, n)
    x, n = norm(x), norm(n)
    if n >= 32 then n = 31 end
    local r = floor(x / 2 ^ n)
    if x >= 2147483648 then
        r = r + (TWO32 - 2 ^ (32 - n)) -- fill the top n bits
        r = r % TWO32
    end
    return r
end

-- integer remainder (BitLib's bit.mod)
function bit.mod(a, b)
    a, b = norm(a), norm(b)
    if b == 0 then error("bit.mod: division by zero", 2) end
    return a % b
end

return bit
