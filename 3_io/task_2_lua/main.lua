local function number(token)
    if not token or token:find('[^%d%+%-%.eE]') then return nil end
    local value = tonumber(token)
    if not value or value ~= value or math.abs(value) == math.huge then return nil end
    return value
end

local function tokens(line)
    local result = {}
    for token in line:gmatch('%S+') do result[#result + 1] = token end
    return result
end

local function format_number(value)
    if math.type(value) == 'integer' then return tostring(value) end
    return ('%.17g'):format(value)
end

local function load_matrix(path)
    local file, message = io.open(path, 'r')
    if not file then error('Cannot open input: ' .. message, 0) end
    local lines = {}
    for line in file:lines() do lines[#lines + 1] = line end
    file:close()
    local header = tokens((lines[1] or ''):gsub('^\239\187\191', ''))
    local rows, cols = tonumber(header[1]), tonumber(header[2])
    if #header ~= 2 or not rows or not cols or rows < 1 or cols < 1
        or rows % 1 ~= 0 or cols % 1 ~= 0 or not header[1]:match('^%d+$')
        or not header[2]:match('^%d+$') or rows == math.huge or cols == math.huge then
        error('First line must contain two positive integer dimensions.', 0)
    end
    if #lines ~= rows + 1 then error('Wrong number of matrix rows.', 0) end
    local matrix = {}
    for row = 1, rows do
        local values = tokens(lines[row + 1])
        if #values ~= cols then error('Matrix is not rectangular.', 0) end
        matrix[row] = {}
        for col = 1, cols do
            local value = number(values[col])
            if not value then error('Invalid or nonfinite matrix value.', 0) end
            matrix[row][col] = value
        end
    end
    return matrix
end

local function show(matrix)
    print(('Matrix: %d x %d'):format(#matrix, #matrix[1]))
    for _, row in ipairs(matrix) do
        local values = {}
        for col, value in ipairs(row) do values[col] = format_number(value) end
        print(table.concat(values, ' '))
    end
end

local function index(token, maximum)
    local value = token and token:match('^%d+$') and tonumber(token)
    if not value or value < 1 or value > maximum then return nil end
    return value
end

local function save_matrix(matrix, path)
    local existing = io.open(path, 'r')
    if existing then
        existing:close()
        return nil, 'Error: output already exists; choose a new file name.'
    end
    local file, message = io.open(path, 'w')
    if not file then return nil, 'Cannot save: ' .. message end
    local ok, err = file:write(('%d %d\n'):format(#matrix, #matrix[1]))
    for _, row in ipairs(matrix) do
        if not ok then break end
        local values = {}
        for col, value in ipairs(row) do values[col] = format_number(value) end
        ok, err = file:write(table.concat(values, ' '), '\n')
    end
    local closed, close_error = file:close()
    if not ok or not closed then return nil, 'Cannot save: ' .. tostring(err or close_error) end
    return true
end

local function edit(matrix)
    local dirty = false
    show(matrix)
    print('Commands: show, set row col value, swaprows i j, transpose, save path, exit')
    while true do
        io.write('> '); io.flush()
        local line = io.read('*l')
        if not line then
            if dirty then print('Unsaved changes discarded at end of input.') end
            return
        end
        local args = tokens(line)
        local command = args[1]
        if command == 'show' and #args == 1 then show(matrix)
        elseif command == 'set' and #args == 4 then
            local row, col, value = index(args[2], #matrix), index(args[3], #matrix[1]), number(args[4])
            if row and col and value then matrix[row][col] = value; dirty = true; print('Updated.')
            else print('Error: invalid index or value.') end
        elseif command == 'swaprows' and #args == 3 then
            local a, b = index(args[2], #matrix), index(args[3], #matrix)
            if a and b then matrix[a], matrix[b] = matrix[b], matrix[a]; dirty = true; print('Rows swapped.')
            else print('Error: invalid row index.') end
        elseif command == 'transpose' and #args == 1 then
            local transposed = {}
            for col = 1, #matrix[1] do
                transposed[col] = {}
                for row = 1, #matrix do transposed[col][row] = matrix[row][col] end
            end
            matrix = transposed; dirty = true; show(matrix)
        elseif command == 'save' then
            local path = line:match('^%s*save%s+(.+)$')
            path = path and path:match('^%s*(.-)%s*$')
            if not path or path == '' then print('Error: specify an output path.')
            else
                local ok, message = save_matrix(matrix, path)
                if ok then dirty = false; print('Saved: ' .. path) else print(message) end
            end
        elseif command == 'exit' and #args == 1 then
            if not dirty then return end
            io.write('Discard unsaved changes? [y/N]: '); io.flush()
            local answer = io.read('*l')
            if answer and (answer:lower():match('^%s*y%s*$') or answer:lower():match('^%s*yes%s*$')) then return end
            print('Continue editing.')
        else print('Error: unknown command or wrong arguments.') end
    end
end

local function main()
    if #arg == 1 and arg[1] == '--help' then print('Usage: lua main.lua <matrix.txt>'); return end
    if #arg ~= 1 then error('Usage: lua main.lua <matrix.txt>', 0) end
    edit(load_matrix(arg[1]))
end

local ok, message = pcall(main)
if not ok then io.stderr:write('Error: ', tostring(message), '\n'); os.exit(2) end
