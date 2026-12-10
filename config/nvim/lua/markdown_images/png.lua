local M = {}
local uv = vim.uv

-- The native backend sends each PNG inline in the terminal protocol.
local max_bytes = 4 * 1024 * 1024

local function dimensions(data)
    if not data or data:sub(1, 16) ~= '\137PNG\r\n\26\n\0\0\0\13IHDR' or #data < 33 then
        return
    end
    local function uint32(offset)
        local a, b, c, d = data:byte(offset, offset + 3)
        return ((a * 256 + b) * 256 + c) * 256 + d
    end
    local width, height = uint32(17), uint32(21)
    if width > 0 and height > 0 and width * height <= 16000000 then
        return { bytes = data, width = width, height = height }
    end
end

function M.read(path, callback)
    uv.fs_open(path, uv.constants.O_RDONLY + uv.constants.O_NONBLOCK, 0, function(open_error, fd)
        if open_error then
            callback()
            return
        end
        local function finish(data)
            uv.fs_close(fd, function()
                callback(dimensions(data))
            end)
        end
        uv.fs_fstat(fd, function(stat_error, stat)
            if stat_error or stat.type ~= 'file' or stat.size < 33 or stat.size > max_bytes then
                finish()
                return
            end
            uv.fs_read(fd, stat.size, 0, function(read_error, data)
                finish(not read_error and data and #data == stat.size and data or nil)
            end)
        end)
    end)
end

return M
