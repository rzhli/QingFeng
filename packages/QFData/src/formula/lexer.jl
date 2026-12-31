# ---------------------------------------------------------------------------
# Formula lexer
#
# Tokenizes the formula language (spec: docs/specs/FormulaEvaluation.md).
# Names follow the reference rules observed in the samples: a name may span
# several words (`N Row`, `Col Standardize`, `t Density`), may contain digits,
# `_` and `#`, and is compared case- and whitespace-insensitively. Column
# references are `:name`, `:name with spaces`, or `:"any text"n`. A lone `.`
# is the missing-value literal; `.5` is a number. Strings use `\!"`-style
# escapes. `//` and `/* */` comments are skipped.
# ---------------------------------------------------------------------------

struct Token
    kind::Symbol      # :number :string :name :colref :missing :op :lparen :rparen
                      # :lbrace :rbrace :lbracket :rbracket :comma :semicolon :eof
    text::String
    value::Any
    pos::Int
end

const _TWO_CHAR_OPS = ("==", "!=", "<=", ">=", "||", "<<", "|=")
const _THREE_CHAR_OPS = ("|/=",)
const _ONE_CHAR_OPS = ('+', '-', '*', '/', '^', '<', '>', '=', '&', '|', '!', '`')

_isnamestart(c::Char) = isletter(c) || c == '_'
_isnamechar(c::Char) = isletter(c) || isdigit(c) || c == '_' || c == '#'

"""
    normalize_name(s) -> Symbol

The reference language compares names ignoring case and whitespace:
`N Row` ≡ `nrow` ≡ `NRow`.
"""
normalize_name(s::AbstractString) = Symbol(lowercase(replace(String(s), r"\s+" => "")))

# Name characters: the formula language is strict; the script layer (P5)
# also allows `'` and `%` inside words (the reference's own menu items carry
# them: "Student's t", "Cronbach's Alpha", "Total %"). The script layer also
# treats `-` between letters as part of a word ("Newman-Keuls",
# "Leave-One-Out") and lets a word after a space start with a digit
# ("Rule 1 2S"). Formula behavior is unchanged (`script = false`).
_wordchar(c::Char, script::Bool) =
    script ? (_isnamechar(c) || c == '\'' || c == '%') : _isnamechar(c)

_wordstart(c::Char, script::Bool) =
    _isnamestart(c) || (script && (isdigit(c) || c == '\'' || c == '%'))

function _scan_word(cs::Vector{Char}, m::Int, script::Bool)
    n = length(cs)
    while m <= n
        if _wordchar(cs[m], script)
            m += 1
        elseif script && cs[m] == '-' && m < n && isletter(cs[m + 1])
            m += 2
        else
            break
        end
    end
    return m
end

# Read one (possibly multi-word) name starting at cs[i]; return (name, next index).
function _lexname(cs::Vector{Char}, i::Int; script::Bool = false)
    n = length(cs)
    j = _scan_word(cs, i, script)
    name = String(cs[i:j-1])
    stop = j
    while true
        k = stop
        while k <= n && cs[k] == ' '; k += 1; end
        (k <= n && k > stop && _wordstart(cs[k], script)) || break
        m = _scan_word(cs, k, script)
        name *= " " * String(cs[k:m-1])
        stop = m
    end
    return name, stop
end

# Read a double-quoted string starting at cs[i]; return (text, index after quote).
function _lexstring(cs::Vector{Char}, i::Int)
    n = length(cs)
    j = i + 1
    buf = IOBuffer()
    while j <= n
        c = cs[j]
        if c == '\\' && j < n && cs[j+1] == '['
            # \[ ... ]\ literal string (JSL): copy the body verbatim
            k = j + 2
            while k < n && !(cs[k] == ']' && cs[k+1] == '\\')
                print(buf, cs[k])
                k += 1
            end
            k < n || throw(ArgumentError("Unterminated \\[...]\\ string starting at position $i."))
            j = k + 2
        elseif c == '\\' && j + 2 <= n && cs[j+1] == '!'
            e = cs[j+2]
            print(buf, e == '"' ? '"' : e == 'n' ? '\n' : e == 't' ? '\t' :
                       e == 'r' ? '\r' : e == '\\' ? '\\' : string('\\', '!', e))
            j += 3
        elseif c == '\\' && j < n && (cs[j+1] == '"' || cs[j+1] == '\\')
            # C-style escapes, as emitted by QFScript's script_string
            print(buf, cs[j+1])
            j += 2
        elseif c == '"'
            return String(take!(buf)), j + 1
        else
            print(buf, c)
            j += 1
        end
    end
    throw(ArgumentError("Unterminated string starting at position $i."))
end

"""
    tokenize(src; newlines = false) -> Vector{Token}

With `newlines = true` (used by the script layer) a line break becomes a
`:newline` token, so statements may be separated by newlines as well as by
`;`; `\r\n` counts as one break.
"""
function tokenize(src::AbstractString; newlines::Bool = false)
    cs = collect(String(src))
    n = length(cs)
    toks = Token[]
    i = 1
    while i <= n
        c = cs[i]
        if newlines && (c == '\n' || c == '\r')
            if c == '\r' && i < n && cs[i + 1] == '\n'
                i += 1
            end
            push!(toks, Token(:newline, "\n", nothing, i))
            i += 1
        elseif isspace(c)
            i += 1
        elseif c == '/' && i < n && cs[i+1] == '/'
            while i <= n && cs[i] != '\n'; i += 1; end
        elseif c == '/' && i < n && cs[i+1] == '*'
            j = i + 2
            while j < n && !(cs[j] == '*' && cs[j+1] == '/'); j += 1; end
            j < n || throw(ArgumentError("Unterminated comment starting at position $i."))
            i = j + 2
        elseif isdigit(c) || (c == '.' && i < n && isdigit(cs[i+1]))
            j = i
            while j <= n && (isdigit(cs[j]) || cs[j] == '.'); j += 1; end
            if j <= n && (cs[j] == 'e' || cs[j] == 'E')
                k = j + 1
                k <= n && (cs[k] == '+' || cs[k] == '-') && (k += 1)
                if k <= n && isdigit(cs[k])
                    j = k
                    while j <= n && isdigit(cs[j]); j += 1; end
                end
            end
            txt = String(cs[i:j-1])
            v = tryparse(Float64, txt)
            v === nothing && throw(ArgumentError("Bad number '$txt' at position $i."))
            push!(toks, Token(:number, txt, v, i))
            i = j
        elseif c == '.'
            push!(toks, Token(:missing, ".", missing, i))
            i += 1
        elseif c == '"'
            s, j = _lexstring(cs, i)
            push!(toks, Token(:string, s, s, i))
            i = j
        elseif c == ':'
            j = i + 1
            while j <= n && cs[j] == ' '; j += 1; end
            if j <= n && cs[j] == ':'
                push!(toks, Token(:op, "::", nothing, i))
                i = j + 1
            elseif j <= n && cs[j] in ('*', '/', '+', '-', '^')
                push!(toks, Token(:op, string(':', cs[j]), nothing, i))
                i = j + 1
            elseif j <= n && cs[j] == '"'
                s, k = _lexstring(cs, j)
                (k <= n && cs[k] == 'n') ||
                    throw(ArgumentError("A quoted column name must be written :\"name\"n (position $i)."))
                push!(toks, Token(:colref, s, s, i))
                i = k + 1
            elseif j <= n && _isnamestart(cs[j])
                name, k = _lexname(cs, j; script = newlines)
                while newlines && k + 2 <= n && cs[k] == '.' && cs[k + 1] == ' ' && _isnamestart(cs[k + 2])
                    suffix, k = _lexname(cs, k + 2; script = true)
                    name *= ". " * suffix
                end
                push!(toks, Token(:colref, name, name, i))
                i = k
            else
                throw(ArgumentError("Expected a column name after ':' at position $i."))
            end
        elseif _isnamestart(c)
            name, j = _lexname(cs, i; script = newlines)
            push!(toks, Token(:name, name, name, i))
            i = j
        elseif i + 1 < n && String(cs[i:i+2]) in _THREE_CHAR_OPS
            push!(toks, Token(:op, String(cs[i:i+2]), nothing, i))
            i += 3
        elseif i < n && String(cs[i:i+1]) in _TWO_CHAR_OPS
            push!(toks, Token(:op, String(cs[i:i+1]), nothing, i))
            i += 2
        elseif c in _ONE_CHAR_OPS
            push!(toks, Token(:op, string(c), nothing, i))
            i += 1
        elseif c == '('; push!(toks, Token(:lparen, "(", nothing, i)); i += 1
        elseif c == ')'; push!(toks, Token(:rparen, ")", nothing, i)); i += 1
        elseif c == '{'; push!(toks, Token(:lbrace, "{", nothing, i)); i += 1
        elseif c == '}'; push!(toks, Token(:rbrace, "}", nothing, i)); i += 1
        elseif c == '['; push!(toks, Token(:lbracket, "[", nothing, i)); i += 1
        elseif c == ']'; push!(toks, Token(:rbracket, "]", nothing, i)); i += 1
        elseif c == ','; push!(toks, Token(:comma, ",", nothing, i)); i += 1
        elseif c == ';'; push!(toks, Token(:semicolon, ";", nothing, i)); i += 1
        else
            throw(ArgumentError("Unexpected character '$c' at position $i."))
        end
    end
    push!(toks, Token(:eof, "", nothing, n + 1))
    return toks
end
