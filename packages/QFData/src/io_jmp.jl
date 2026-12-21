# Bounded reader for the observed little-endian, uncompressed JMP format-7
# layout. See docs/evidence/jmp-bioprocess-case-20261107.md. The compatibility
# table, records, column directory and every column's storage must match this
# profile; an unknown layout is an error, never a request to guess offsets.

const _JMP_COMPATIBILITY_SHA256 =
    "50b4c9cd44c87b68316a6b3ca2d8afc1c3fe36973484b504ebdb8aa42d9dd9ef"
const _JMP_COMPRESSED_MAGIC = UInt8[0xef, 0xbe, 0xfe, 0xca]

mutable struct _JMPReader
    bytes::Vector{UInt8}
    pos::Int                     # one-based, end is exclusive
    stop::Int
end

_jmp_error(message) = throw(ArgumentError("Unsupported or invalid JMP table: $message"))
function _jmp_take(r::_JMPReader, n::Int)
    0 <= n <= r.stop - r.pos || _jmp_error("record exceeds its boundary at byte $(r.pos - 1).")
    p = r.pos
    r.pos += n
    return @view r.bytes[p:r.pos-1]
end

function _jmp_uint(r::_JMPReader, width::Int)
    value = zero(UInt64)
    for (i, byte) in enumerate(_jmp_take(r, width))
        value |= UInt64(byte) << (8 * (i - 1))
    end
    value <= typemax(Int) || _jmp_error("integer exceeds supported bounds.")
    return Int(value)
end

function _jmp_text(bytes)
    s = String(Vector{UInt8}(bytes))
    isvalid(s) || _jmp_error("invalid UTF-8 text.")
    return s
end

function _jmp_end(r::_JMPReader)
    r.pos == r.stop || _jmp_error("unconsumed bytes at byte $(r.pos - 1).")
end

# Both section sizes and each TLV's size are checked, including unknown tags.
function _jmp_section(r::_JMPReader, width::Int)
    count = _jmp_uint(r, 2)
    length = _jmp_uint(r, width)
    count <= div(length, 2 + width) || _jmp_error("invalid record count.")
    start = r.pos
    _jmp_take(r, length)
    section = _JMPReader(r.bytes, start, r.pos)
    records = NamedTuple{(:tag, :offset, :length),Tuple{Int,Int,Int}}[]
    for _ in 1:count
        tag = _jmp_uint(section, 2)
        n = _jmp_uint(section, width)
        offset = section.pos - 1
        _jmp_take(section, n)
        push!(records, (; tag, offset, length = n))
    end
    _jmp_end(section)
    return records
end

_jmp_record(bytes, rec) = _JMPReader(bytes, rec.offset + 1, rec.offset + rec.length + 1)
_jmp_raw(bytes, records) = [Dict("tag" => rec.tag, "offset" => rec.offset,
    "length" => rec.length, "hex" => bytes2hex(@view bytes[rec.offset+1:rec.offset+rec.length]))
    for rec in records]

function _jmp_expressions(bytes, records)
    expressions = String[]
    for rec in records
        rec.tag == 7 || continue
        r = _jmp_record(bytes, rec)
        terminated = false
        while r.pos < r.stop
            n = _jmp_uint(r, 4)
            if n == 0xffffffff
                terminated = true
                break
            end
            push!(expressions, _jmp_text(_jmp_take(r, n)))
        end
        terminated || _jmp_error("column properties lack their terminator.")
        _jmp_end(r)
    end
    return expressions
end

# The table-script record stores Name(body), not a separate name and body.
# Split only that outer wrapper; the enclosed JSL remains inert source text.
function _jmp_script(source::String)
    m = match(r"^\"((?:\\!.|[^\"])*)\"n\((.*)\)$"s, source)
    if m !== nothing
        name = replace(String(m[1]), "\\!\"" => "\"", "\\!N" => "\n", "\\!R" => "\r")
        return TableScript(name, String(m[2]))
    end
    m = match(r"^([A-Za-z][A-Za-z0-9_ ]*)\((.*)\)$"s, source)
    m === nothing && _jmp_error("unrecognized table-script wrapper.")
    return TableScript(String(m[1]), String(m[2]))
end

function _jmp_var_string(r::_JMPReader)
    n = _jmp_uint(r, 1)
    if n == 0xff
        n = _jmp_uint(r, 4)
    end
    return _jmp_text(_jmp_take(r, n))
end

function _jmp_scripts(bytes, blocks)
    scripts = TableScript[]
    originals = Dict{String,Any}[]
    table_vars = Dict{String,Any}()
    for rec in blocks
        rec.tag == 3 || continue
        r = _jmp_record(bytes, rec)
        count = _jmp_uint(r, 2)
        count <= div(r.stop - r.pos, 3) || _jmp_error("invalid script count.")
        for _ in 1:count
            entry_type = _jmp_uint(r, 1)
            if entry_type == 3
                n = _jmp_uint(r, 4)
                offset = r.pos - 1
                source = _jmp_text(_jmp_take(r, n))
                push!(scripts, _jmp_script(source))
                push!(originals, Dict("offset" => offset, "length" => n, "source" => source))
            elseif entry_type == 2
                k = _jmp_var_string(r)
                v = _jmp_var_string(r)
                table_vars[k] = v
            elseif entry_type == 1
                k = _jmp_var_string(r)
                raw = zero(UInt64)
                for (j, byte) in enumerate(_jmp_take(r, 8))
                    raw |= UInt64(byte) << (8 * (j - 1))
                end
                v = reinterpret(Float64, raw)
                table_vars[k] = isnan(v) ? missing : v
            else
                _jmp_error("table variables use an unsupported encoding ($entry_type).")
            end
        end
        _jmp_end(r)
    end
    return scripts, originals, table_vars
end

function _jmp_decode_numeric_payload(r::_JMPReader, width::Int, rows::Int, name::String)
    r.stop - r.pos == rows * width || _jmp_error("numeric payload size mismatch for $(repr(name)).")
    data = Vector{Union{Missing,Float64}}(undef, rows)
    if width == 8
        for i in 1:rows
            raw = zero(UInt64)
            for (j, byte) in enumerate(_jmp_take(r, 8))
                raw |= UInt64(byte) << (8 * (j - 1))
            end
            value = reinterpret(Float64, raw)
            data[i] = isnan(value) ? missing : value
        end
    elseif width == 1
        for i in 1:rows
            raw = reinterpret(Int8, first(_jmp_take(r, 1)))
            data[i] = raw == typemin(Int8) ? missing : Float64(raw)
        end
    elseif width == 2
        for i in 1:rows
            raw = UInt16(0)
            for (j, byte) in enumerate(_jmp_take(r, 2))
                raw |= UInt16(byte) << (8 * (j - 1))
            end
            sval = reinterpret(Int16, raw)
            data[i] = sval == typemin(Int16) ? missing : Float64(sval)
        end
    elseif width == 4
        for i in 1:rows
            raw = UInt32(0)
            for (j, byte) in enumerate(_jmp_take(r, 4))
                raw |= UInt32(byte) << (8 * (j - 1))
            end
            sval = reinterpret(Int32, raw)
            data[i] = sval == typemin(Int32) ? missing : Float64(sval)
        end
    else
        _jmp_error("unsupported numeric width $width for column $(repr(name)).")
    end
    return data
end

function _jmp_decode_text_payload(r::_JMPReader, width::Int, rows::Int)
    if width > 0
        width <= div(r.stop - r.pos, max(rows, 1)) || _jmp_error("text width exceeds payload.")
        r.stop - r.pos == rows * width || _jmp_error("fixed text payload size mismatch.")
        data = Vector{String}(undef, rows)
        for i in 1:rows
            raw = _jmp_take(r, width)
            z = findfirst(iszero, raw)
            if z !== nothing
                all(iszero, @view raw[z:end]) || _jmp_error("nonzero text padding.")
                raw = @view raw[1:z-1]
            end
            data[i] = _jmp_text(raw)
        end
        return data
    else
        payload_len = _jmp_uint(r, 8)
        payload_len == r.stop - r.pos || _jmp_error("variable text payload size mismatch.")
        len_width = _jmp_uint(r, 1)
        len_width in (1, 2, 4) || _jmp_error("only 1/2/4-byte text lengths are supported.")
        maximum_length = _jmp_uint(r, 4)
        lengths = Vector{Int}(undef, rows)
        total = 0
        for i in 1:rows
            n = _jmp_uint(r, len_width)
            n <= maximum_length || _jmp_error("text length exceeds its maximum.")
            lengths[i] = n
            total += n
        end
        total == r.stop - r.pos || _jmp_error("variable text lengths do not cover the payload.")
        return String[_jmp_text(_jmp_take(r, n)) for n in lengths]
    end
end

function _jmp_decompress_payload(r::_JMPReader, max_uncompressed::Int, name::String)
    r.stop - r.pos >= 24 || _jmp_error("truncated compressed payload for $(repr(name)).")
    inner_kind = _jmp_uint(r, 1)
    comp_type = _jmp_uint(r, 1)
    _jmp_take(r, 2) # reserved
    _jmp_take(r, 4) == _JMP_COMPRESSED_MAGIC ||
        _jmp_error("unrecognized compressed block header for $(repr(name)).")
    comp_len = _jmp_uint(r, 8)
    uncomp_len = _jmp_uint(r, 8)
    comp_len == r.stop - r.pos || _jmp_error("compressed payload size mismatch for $(repr(name)).")
    0 <= uncomp_len <= max_uncompressed || _jmp_error("decompressed payload exceeds size limit for $(repr(name)).")
    comp_type == 1 || _jmp_error("unsupported compression algorithm $comp_type for $(repr(name)).")
    compressed = Vector{UInt8}(_jmp_take(r, comp_len))
    decompressed = try
        CodecZlib.transcode(CodecZlib.GzipDecompressor, compressed)
    catch
        _jmp_error("failed to decompress payload for $(repr(name)).")
    end
    length(decompressed) == uncomp_len ||
        _jmp_error("decompressed payload length mismatch for $(repr(name)).")
    return inner_kind, _JMPReader(decompressed, 1, length(decompressed) + 1)
end

function _jmp_column(bytes, start, stop, rows; max_bytes::Int = 134217728)
    r = _JMPReader(bytes, start + 1, stop + 1)
    name = _jmp_text(_jmp_take(r, _jmp_uint(r, 2)))
    isempty(name) && _jmp_error("empty column name.")
    header_start = r.pos
    kind = _jmp_uint(r, 1)
    compressed = false
    is_numeric = false
    if kind in (1, 10)
        compressed = (kind == 10)
        is_numeric = true
        _jmp_take(r, 4) # format / display width / decimal metadata
        width = _jmp_uint(r, 4)
        width in (1, 2, 4, 8) || _jmp_error("unsupported numeric storage for column $(repr(name)).")
        _jmp_take(r, 2) # flags
    elseif kind in (255, 254, 252)
        is_numeric = true
        _jmp_take(r, 3) # compact integer display metadata
        width = _jmp_uint(r, 4)
        expected_w = kind == 255 ? 1 : (kind == 254 ? 2 : 4)
        width == expected_w || _jmp_error("unsupported compact numeric storage for column $(repr(name)).")
        _jmp_take(r, 2) # flags
    elseif kind in (2, 9)
        compressed = (kind == 9)
        _jmp_take(r, 3) == UInt8[2, 0, 0] ||
            _jmp_error("unsupported text storage for column $(repr(name)).")
        width = _jmp_uint(r, 4)
        _jmp_take(r, 2) # flags
    else
        _jmp_error("column $(repr(name)) has unsupported storage type $kind.")
    end
    header_hex = bytes2hex(@view bytes[header_start:r.pos-1])
    properties = _jmp_section(r, 8)
    attributes = _jmp_section(r, 4)
    expressions = _jmp_expressions(bytes, properties)
    # Keep JSL formulas in metadata, not as live Formula properties: an edit to
    # another column must not trigger unsupported or unrequested JSL evaluation.
    model = is_numeric ? :Continuous : :Nominal
    for rec in attributes
        rec.tag == 23 || continue
        ar = _jmp_record(bytes, rec)
        code = _jmp_uint(ar, 2)
        _jmp_end(ar)
        if code == 0
            model = :Continuous
        elseif code == 1
            model = :Ordinal
        elseif code == 2
            model = :Nominal
        else
            model = is_numeric ? :Continuous : :Nominal
        end
    end
    data_offset = r.pos - 1
    if compressed
        inner_kind, pr = _jmp_decompress_payload(r, max_bytes, name)
        _jmp_end(r)
        if is_numeric
            inner_kind == 1 || _jmp_error("unexpected compressed numeric inner kind $inner_kind for $(repr(name)).")
            data = _jmp_decode_numeric_payload(pr, width, rows, name)
        else
            inner_kind == 2 || _jmp_error("unexpected compressed text inner kind $inner_kind for $(repr(name)).")
            data = _jmp_decode_text_payload(pr, width, rows)
        end
        _jmp_end(pr)
    elseif is_numeric
        data = _jmp_decode_numeric_payload(r, width, rows, name)
        _jmp_end(r)
    else
        data = _jmp_decode_text_payload(r, width, rows)
        _jmp_end(r)
    end
    metadata = Dict("name" => name, "offset" => start, "end" => stop,
        "data_offset" => data_offset, "storage_header_hex" => header_hex,
        "properties" => expressions, "property_records" => _jmp_raw(bytes, properties),
        "attributes" => _jmp_raw(bytes, attributes))
    return Column(name, data; modeling_type = model, properties = _jmp_live_properties(expressions)), metadata
end

# Saved column properties with a direct counterpart become live properties.
# Only the plain literal forms are read; anything else (formulas included)
# stays in `metadata["jmp"]` untouched, as before.
function _jmp_live_properties(expressions)
    props = ColumnProperty[]
    quoted(text) = String[replace(m.captures[1], "\\\"" => "\"") for m in eachmatch(r"\"((?:[^\"\\]|\\.)*)\"", text)]
    number(text, key) = begin
        m = match(Regex(key * raw"\(\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)"), text)
        m === nothing ? nothing : tryparse(Float64, m.captures[1])
    end
    pair_numbers(text, key) = begin
        m = match(Regex(key * raw"\(\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?)(?:\s*,\s*(-?[0-9.]+(?:[eE][-+]?[0-9]+)?))?\s*\)"), text)
        m === nothing && return (nothing, nothing)
        v1 = tryparse(Float64, m.captures[1])
        v2 = m.captures[2] === nothing ? nothing : tryparse(Float64, m.captures[2])
        return (v1, v2)
    end
    for e in expressions
        try
            if (m = match(r"^Notes\(\s*\"((?:[^\"\\]|\\.)*)\"\s*\)$"s, e)) !== nothing
                push!(props, Notes(m.captures[1]))
            elseif (m = match(r"^Units\(\s*\"((?:[^\"\\]|\\.)*)\"\s*\)$"s, e)) !== nothing
                push!(props, Units(m.captures[1]))
            elseif (m = match(r"^Design Role\(\s*Design ?Role\(\s*\"?([^\"\)]+?)\"?\s*\)\s*\)$", e)) !== nothing
                push!(props, DesignRole(strip(m.captures[1])))
            elseif (m = match(r"^Value Order\(\s*\{\s*Custom Order\(\s*\{(.*)\}\s*\)\s*\}\s*\)$"s, e)) !== nothing
                levels = quoted(m.captures[1])
                isempty(levels) || push!(props, ValueOrder(levels))
            elseif (m = match(r"^Coding\(\s*\{\s*(-?[0-9.eE+-]+)\s*,\s*(-?[0-9.eE+-]+)\s*\}\s*\)$", e)) !== nothing
                push!(props, Coding(parse(Float64, m.captures[1]), parse(Float64, m.captures[2])))
            elseif (m = match(r"^Mixture\(\s*\{\s*(-?[0-9.eE+-]+)\s*,\s*(-?[0-9.eE+-]+)\b", e)) !== nothing
                if !any(p -> p isa Coding, props)
                    lo_m, hi_m = parse(Float64, m.captures[1]), parse(Float64, m.captures[2])
                    lo_m < hi_m && push!(props, Coding(lo_m, hi_m))
                end
            elseif startswith(e, "Response Limits(")
                g = match(r"Goal\(\s*\"?([A-Za-z ]+?)\"?\s*\)", e)
                if g !== nothing
                    lo, ld = pair_numbers(e, "Lower")
                    mi, md = pair_numbers(e, "Middle")
                    up, hd = pair_numbers(e, "Upper")
                    push!(props, ResponseLimits(goal = strip(g.captures[1]), lower = lo, middle = mi, upper = up,
                        importance = number(e, "Importance"), low_d = ld, mid_d = md, high_d = hd))
                end
            end
        catch err
            err isa ArgumentError || rethrow()     # an unreadable property stays raw metadata only
        end
    end
    return props
end

function _jmp_groups(bytes, properties, tag::Int, item_names::Vector{String})
    groups = Dict{String,Any}[]
    for rec in properties
        rec.tag == tag || continue
        r = _jmp_record(bytes, rec)
        try
            count = _jmp_uint(r, 4)
            for _ in 1:count
                nlen = _jmp_uint(r, 4)
                gname = strip(_jmp_text(_jmp_take(r, nlen)))
                gcount = _jmp_uint(r, 4)
                gstart = _jmp_uint(r, 4)
                isempty(gname) && continue
                lo = gstart + 1
                hi = min(gstart + gcount, length(item_names))
                if 1 <= lo <= hi
                    push!(groups, Dict{String,Any}(
                        "name" => gname,
                        "items" => item_names[lo:hi],
                    ))
                end
            end
        catch err
            err isa ArgumentError || rethrow()
            empty!(groups)
        end
    end
    return groups
end

function _jmp_apply_groups!(metadata::Dict{String,Any}, bytes, properties,
                            cols::Vector{Column}, scripts::Vector{TableScript})
    col_groups = _jmp_groups(bytes, properties, 17, String[c.name for c in cols])
    if !isempty(col_groups)
        attrs = get!(metadata, "desktop_columns", Dict{String,Any}())
        groups = get!(metadata, "desktop_column_groups", Dict{String,Any}())
        group_order = String[]
        for g in col_groups
            gname = String(g["name"])
            push!(group_order, gname)
            groups[gname] = Dict{String,Any}("collapsed" => false)
            for cname in g["items"]
                cdict = get!(attrs, String(cname), Dict{String,Any}())
                cdict["group"] = gname
            end
        end
        metadata["desktop_column_group_order"] = group_order
    end
    script_groups = _jmp_groups(bytes, properties, 23, String[s.name for s in scripts])
    if !isempty(script_groups)
        metadata["desktop_script_groups"] = script_groups
    end
    return nothing
end

"""
    read_jmp(path; max_bytes = 134217728, max_cells = 10000000) -> DataTable

Read the observed little-endian format-7 `.jmp` table profile: uncompressed or
gzip-compressed Float64 and compact signed integers (Int8/Int16/Int32),
fixed-width UTF-8, and variable-length UTF-8 (1/2/4-byte row lengths), plus
table variables and column properties. Other layouts fail with `ArgumentError`.
This is a read-only importer.

Stored scripts and formulas are preserved as text and never run by import.
Formulas remain in raw metadata rather than live `Formula` properties.
Column properties and unknown table records are retained in `metadata["jmp"]`
as text or hex with source offsets and SHA-256. Row-state bytes are retained
there but are not applied; `metadata["import_warnings"]` records that limitation.
Save the imported table as `.qf` to retain this metadata.
"""
function read_jmp(path::AbstractString; max_bytes::Integer = 134217728,
                  max_cells::Integer = 10000000)
    isfile(path) || throw(ArgumentError("JMP table does not exist: $path"))
    max_bytes > 0 && max_cells > 0 || throw(ArgumentError("Import limits must be positive."))
    filesize(path) <= max_bytes || _jmp_error("file exceeds max_bytes=$max_bytes.")
    bytes = open(path) do io
        read(io, Int(min(max_bytes, typemax(Int) - 1)) + 1)
    end
    length(bytes) <= max_bytes || _jmp_error("file exceeds max_bytes=$max_bytes.")
    length(bytes) >= 388 || _jmp_error("truncated header.")
    bytes2hex(SHA.sha256(@view bytes[1:364])) == _JMP_COMPATIBILITY_SHA256 ||
        _jmp_error("unrecognized compatibility header; export this table to CSV in JMP.")
    r = _JMPReader(bytes, 365, length(bytes) + 1)
    _jmp_uint(r, 4) == 7 || _jmp_error("only observed format version 7 is supported.")
    rows = _jmp_uint(r, 8)
    columns = _jmp_uint(r, 4)
    columns > 0 || _jmp_error("empty column directories are unsupported.")
    rows <= length(bytes) || _jmp_error("row count exceeds the possible uncompressed payload.")
    rows <= div(max_cells, columns) || _jmp_error("table exceeds max_cells=$max_cells.")
    _jmp_uint(r, 2) == 0 || _jmp_error("unsupported table flags.")
    properties = _jmp_section(r, 4)
    encodings = [rec for rec in properties if rec.tag == 6]
    length(encodings) == 1 || _jmp_error("missing or duplicate text encoding.")
    encoding = encodings[1]
    @view(bytes[encoding.offset+1:encoding.offset+encoding.length]) == codeunits("utf-8\0") ||
        _jmp_error("only UTF-8 tables are supported.")
    blocks = _jmp_section(r, 8)
    directory_offset = r.pos - 1
    _jmp_uint(r, 4) == columns || _jmp_error("column counts disagree.")
    columns <= div(r.stop - r.pos, 8) || _jmp_error("truncated column directory.")
    offsets = [_jmp_uint(r, 8) for _ in 1:columns]
    first(offsets) == r.pos - 1 || _jmp_error("column directory does not meet first column.")
    all(i -> offsets[i] < offsets[i+1], 1:columns-1) || _jmp_error("column offsets are not ordered.")
    last(offsets) < length(bytes) || _jmp_error("column offset exceeds file.")
    push!(offsets, length(bytes))
    cols = Column[]
    column_metadata = Dict{String,Any}[]
    max_col_bytes = Int(min(max_bytes, typemax(Int) - 1))
    for i in 1:columns
        col, metadata = _jmp_column(bytes, offsets[i], offsets[i+1], rows; max_bytes = max_col_bytes)
        push!(cols, col)
        push!(column_metadata, metadata)
    end
    scripts, originals, table_vars = _jmp_scripts(bytes, blocks)
    warnings = String[]
    if any(c -> any(s -> startswith(s, "Formula("), c["properties"]), column_metadata)
        push!(warnings, "JMP formulas are stored as cached values and are not recalculated.")
    end
    states = [rec for rec in blocks if rec.tag == 16]
    for rec in states
        rec.length == rows * 8 || _jmp_error("unsupported row-state layout.")
        if any(!iszero, @view bytes[rec.offset+1:rec.offset+rec.length])
            push!(warnings, "JMP row states are preserved as raw metadata and have not been applied; review row exclusions before analysis.")
        end
    end
    metadata = Dict{String,Any}("import_format" => "jmp", "source_path" => abspath(path),
        "import_warnings" => warnings, "jmp" => Dict(
            "profile" => "format-7-le-observed", "version" => 7,
            "sha256" => bytes2hex(SHA.sha256(bytes)), "file_size" => length(bytes),
            "column_directory_offset" => directory_offset,
            "table_properties" => _jmp_raw(bytes, properties),
            "table_blocks" => _jmp_raw(bytes, blocks), "columns" => column_metadata,
            "scripts" => originals, "table_variables" => table_vars,
            "scripts_executed" => false,
            "formula_values_are_cached" => true,
            "row_states_applied" => false))
    _jmp_apply_groups!(metadata, bytes, properties, cols, scripts)
    return DataTable(splitext(basename(path))[1]; columns = cols,
        table_scripts = scripts, metadata = metadata)
end
