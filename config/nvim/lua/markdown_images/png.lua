local M = {}
local uv = vim.uv

-- The native backend sends each PNG inline in the terminal protocol.
local max_bytes = 4 * 1024 * 1024

--- Decode four bytes in PNG's big-endian order from the given byte offset.
local function uint32(data, offset)
    local a, b, c, d = data:byte(offset, offset + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

--- Return the PNG bytes and dimensions if the header and pixel count are valid.
local function dimensions(data)
    if not data or data:sub(1, 16) ~= '\137PNG\r\n\26\n\0\0\0\13IHDR' or #data < 33 then
        return
    end
    local width, height = uint32(data, 17), uint32(data, 21)
    if width > 0 and height > 0 and width * height <= 16000000 then
        return { bytes = data, width = width, height = height }
    end
end

--- Read an open regular file within the byte limit and close it before reporting back.
local function read_file(fd, callback)
    --- Close the descriptor on every outcome before returning valid PNG data.
    local function finish(data)
        uv.fs_close(fd, function()
            callback(dimensions(data))
        end)
    end

    uv.fs_fstat(fd, function(stat_error, stat)
        -- Check the open descriptor before allocating space for its contents.
        if stat_error or stat.type ~= 'file' or stat.size < 33 or stat.size > max_bytes then
            finish()
            return
        end
        uv.fs_read(fd, stat.size, 0, function(read_error, data)
            -- A short read may mean the file changed while it was being read.
            finish(not read_error and data and #data == stat.size and data or nil)
        end)
    end)
end

--- Read a local PNG asynchronously. Call back without an image if unusable.
function M.read(path, callback)
    -- A path might name a pipe. Open it without blocking before checking its type.
    uv.fs_open(path, uv.constants.O_RDONLY + uv.constants.O_NONBLOCK, 0, function(open_error, fd)
        if open_error then
            callback()
            return
        end
        read_file(fd, callback)
    end)
end

return M
