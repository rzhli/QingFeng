# ---------------------------------------------------------------------------
# Script parser — statement grammar on top of the QFData formula lexer
#
# Reuses `QFData.tokenize(src; newlines = true)` (multi-word names, `:col`
# and `:"name"n` references, strings, comments, `{}` and `[]` tokens) and
# mirrors the formula parser's Pratt loop with the script extensions the
# reference corpus needs:
#
#   * `obj << Message( args )` — message send, left-assoc, binding power 2;
#     a bare `obj << Message` (no parentheses) is a send with no arguments.
#     Parsed as `Expr(:send, obj, rhs)`; the evaluator destructures the rhs.
#   * line breaks act as statement separators (equivalent to `;`); runs of
#     separators collapse and trailing separators are dropped, so trailing
#     commas in argument lists are accepted (`List( a, b, )` is Observed).
#   * postfix `i++` / `i--` (the `For` increment idiom) parse to
#     `Expr(:call, :increment / :decrement, target)`.
#   * `[ ... ]` literals parse to `Expr(:matrix, items...)`; rows are written
#     as `{ }` lists or `J(...)`, not whitespace-separated (Inferred cut).
#
# The AST is the same data-only Julia `Expr` tree the formula layer uses
# (`Expr(:col, name)`, `Expr(:call, head, args…)`, `Expr(:list, items…)`,
# `Expr(:block, stmts…)`); nothing is ever run through `Base.eval`.
# ---------------------------------------------------------------------------

const _SCRIPT_INFIX = Dict{String,Tuple{Symbol,Int,Bool}}(   # text => (head, binding power, right-assoc)
    "="  => (:assign, 1, true),
    "|"  => (:or, 2, false),
    "|=" => (:appendassign, 1, true), "|/=" => (:appendassign, 1, true),
    "<<" => (:send, 2, false),
    "&"  => (:and, 3, false),
    "==" => (:equal, 4, false), "!=" => (:notequal, 4, false),
    "<"  => (:less, 4, false),  "<=" => (:lessorequal, 4, false),
    ">"  => (:greater, 4, false), ">=" => (:greaterorequal, 4, false),
    "||" => (:concat, 5, false), "::" => (:range, 5, false),
    "+"  => (:add, 6, false), "-" => (:subtract, 6, false),
    ":+" => (:add, 6, false), ":-" => (:subtract, 6, false),
    "*"  => (:multiply, 7, false), "/" => (:divide, 7, false),
    ":*" => (:multiply, 7, false), ":/" => (:divide, 7, false),
    "^"  => (:power, 9, true), ":^" => (:power, 9, true),
)
const _SCRIPT_PREFIX_BP = 8

mutable struct _SParser
    toks::Vector{Token}
    pos::Int
    src::String
    spans::IdDict{Expr,UnitRange{Int}}   # call Expr => argument text span
end

_peek(p::_SParser) = p.toks[p.pos]
_advance!(p::_SParser) = (t = p.toks[p.pos]; p.pos += 1; t)

function _expect!(p::_SParser, kind::Symbol, what::AbstractString)
    t = _peek(p)
    t.kind === kind || throw(ArgumentError(
        "Expected $what at position $(t.pos), found " *
        (t.kind === :eof ? "end of script" : "'$(t.text)'") * "."))
    return _advance!(p)
end

const _SCRIPT_SEP = (:semicolon, :newline)
const _SCRIPT_TERMINATORS = (:rparen, :rbrace, :rbracket, :comma, :eof)

function _skip_seps!(p::_SParser)
    while _peek(p).kind in _SCRIPT_SEP
        p.pos += 1
    end
    return p
end

function _parse_sequence(p::_SParser)
    _skip_seps!(p)
    exprs = Any[]
    while true
        _peek(p).kind in _SCRIPT_TERMINATORS && break
        push!(exprs, _parse_expr(p, 0))
        _peek(p).kind in _SCRIPT_SEP || break
        _skip_seps!(p)
    end
    isempty(exprs) &&
        throw(ArgumentError("Expected an expression at position $(_peek(p).pos)."))
    return length(exprs) == 1 ? exprs[1] : Expr(:block, exprs...)
end

function _parse_args(p::_SParser, close::Symbol, what::AbstractString)
    args = Any[]
    while true
        _skip_seps!(p)
        t = _peek(p)
        if t.kind === close
            _advance!(p)
            return args
        end
        push!(args, _parse_sequence(p))
        t = _peek(p)
        if t.kind === :comma
            _advance!(p)
        elseif t.kind === close
            _advance!(p)
            return args
        else
            throw(ArgumentError("Expected ',' or $what at position $(t.pos), found " *
                                (t.kind === :eof ? "end of script" : "'$(t.text)'") * "."))
        end
    end
end

function _parse_expr(p::_SParser, minbp::Int)
    lhs = _parse_prefix(p)
    while true
        t = _peek(p)
        if t.kind === :lbracket
            _advance!(p)
            idx = _parse_args(p, :rbracket, "']'")
            lhs = Expr(:index, lhs, idx...)
            continue
        end
        if t.kind === :lparen
            _advance!(p)
            args = _parse_args(p, :rparen, "')'")
            lhs = Expr(:apply, lhs, args...)
            continue
        end
        if t.kind === :op && t.text == "`"
            _advance!(p)
            lhs = Expr(:call, :transpose, lhs)   # postfix transpose
            continue
        end
        if t.kind === :op && (t.text == "+" || t.text == "-")
            nxt = p.toks[p.pos + 1]
            if nxt.kind === :op && nxt.text == t.text      # `i++` / `i--`
                p.pos += 2
                lhs = Expr(:call, t.text == "+" ? :increment : :decrement, lhs)
                continue
            end
        end
        t.kind === :op || break
        haskey(_SCRIPT_INFIX, t.text) || break
        head, bp, rassoc = _SCRIPT_INFIX[t.text]
        bp < minbp && break
        _advance!(p)
        rhs = _parse_expr(p, rassoc ? bp : bp + 1)
        lhs = head === :send ? Expr(:send, lhs, rhs) : Expr(:call, head, lhs, rhs)
    end
    return lhs
end

function _parse_matrix_literal(p::_SParser)
    rows = Any[]
    row = Any[]
    while true
        _skip_seps!(p)
        t = _peek(p)
        if t.kind === :rbracket
            _advance!(p)
            isempty(row) || push!(rows, row)
            break
        end
        push!(row, _parse_expr(p, 0))
        t = _peek(p)
        if t.kind === :comma
            _advance!(p)
            push!(rows, row)
            row = Any[]
        elseif t.kind === :rbracket
            _advance!(p)
            push!(rows, row)
            break
        elseif t.kind in _SCRIPT_SEP
            _skip_seps!(p)
            if _peek(p).kind === :rbracket
                _advance!(p)
                push!(rows, row)
                break
            end
        end
        # Otherwise, another element follows on the same row (whitespace-separated)
    end
    if isempty(rows)
        return Expr(:matrix)
    elseif all(r -> length(r) == 1, rows)
        # Comma-separated 1D or nested literal: `[1, 2, 3]` or `[ [1, 2], [3, 4] ]`
        return Expr(:matrix, (r[1] for r in rows)...)
    else
        # Whitespace-separated rows with comma row separators: `[1 2 3, 4 5 6]` or `[1 2 3]`
        return Expr(:matrix, (Expr(:matrix, r...) for r in rows)...)
    end
end

function _parse_prefix(p::_SParser)
    t = _advance!(p)
    k = t.kind
    if k === :number || k === :string || k === :missing
        return t.value
    elseif k === :colref
        if lowercase(String(t.value)) == "name" && _peek(p).kind === :lparen
            _advance!(p)
            args = _parse_args(p, :rparen, "')'")
            (length(args) == 1 && args[1] isa AbstractString) ||
                throw(ArgumentError(":Name( ... ) needs one quoted column name."))
            return Expr(:col, String(args[1]))
        end
        return Expr(:col, t.value)
    elseif k === :name
        if _peek(p).kind === :lparen
            lp = _advance!(p).pos
            args = _parse_args(p, :rparen, "')'")
            e = Expr(:call, normalize_name(t.text), args...)
            p.spans[e] = (lp + 1):(p.toks[p.pos - 1].pos - 1)
            return e
        end
        return normalize_name(t.text)
    elseif k === :lparen
        e = _parse_sequence(p)
        _expect!(p, :rparen, "')'")
        return e
    elseif k === :lbrace
        return Expr(:list, _parse_args(p, :rbrace, "'}'")...)
    elseif k === :lbracket
        return _parse_matrix_literal(p)
    elseif k === :op && t.text == "<<"
        return Expr(:message, _parse_prefix(p))    # `<<Fit Lognormal` argument form
    elseif k === :op && t.text == "-"
        return Expr(:call, :minus, _parse_expr(p, _SCRIPT_PREFIX_BP))
    elseif k === :op && t.text == "!"
        return Expr(:call, :not, _parse_expr(p, _SCRIPT_PREFIX_BP))
    elseif k === :eof
        throw(ArgumentError("Unexpected end of script."))
    end
    throw(ArgumentError("Unexpected '$(t.text)' at position $(t.pos)."))
end

"""
    parse_script(text) -> Expr

Parse script text into its statement tree. Statements are separated by `;`
or line breaks; a single statement is returned as-is, several as an
`Expr(:block, …)`. Throws `ArgumentError` with a position on malformed input.
"""
parse_script(text::AbstractString) = parse_script_spans(text)[1]

function parse_script_spans(text::AbstractString)
    src = String(text)
    p = _SParser(tokenize(src; newlines = true), 1, src, IdDict{Expr,UnitRange{Int}}())
    _skip_seps!(p)
    if _peek(p).kind === :eof
        return Expr(:block), p.spans
    end
    e = _parse_sequence(p)
    _skip_seps!(p)
    t = _peek(p)
    t.kind === :eof || throw(ArgumentError("Unexpected '$(t.text)' at position $(t.pos)."))
    return e, p.spans
end
