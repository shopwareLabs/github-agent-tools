#!/usr/bin/env bash
# Finds the simple commands a bash command line runs, without running it.

#######################################
# Parse a command line into the simple commands it runs: in lists, pipelines,
# compound commands, function bodies, and command, backtick and process
# substitutions. Quoted, escaped and commented text, heredoc bodies, redirection
# targets and leading NAME=value assignments are not command words. An
# expansion keeps its source text, so a word built from one never equals a
# literal such as gh.
# Globals:
#   SHELL_CMD_WORDS (set): words of all commands found, quotes removed.
#   SHELL_CMD_START, SHELL_CMD_COUNT (set): per command, the index of its
#     first word in SHELL_CMD_WORDS and its number of words.
# Arguments:
#   $1 the command line.
# Returns:
#   0 when parsed, 2 when the parse budget (nesting depth or step count) is
#   exceeded; SHELL_CMD_WORDS is then empty.
#######################################
shell_commands_parse() {
    # Byte offsets: in a multibyte locale ${s:i:n} counts characters from the start.
    local LC_ALL=C
    SHELL_CMD_WORDS=()
    SHELL_CMD_START=()
    SHELL_CMD_COUNT=()
    _SC_CH=()
    _SC_NEXT_CHUNK=0
    _SC_STEPS=0 _SC_OVER=0 _SC_IN_DELIM=0
    _sc_load "$1"
    # Pending heredocs, one line each: strip-tabs flag, expand flag, delimiter.
    _SC_HEREDOCS=""
    _sc_list "" 0
    if ((_SC_OVER)); then
        SHELL_CMD_WORDS=() SHELL_CMD_START=() SHELL_CMD_COUNT=()
        return 2
    fi
}

# Parse budget. A deeply nested command line can crash Bash's parser, and a
# hook stopped by its timeout allows the command, so a line past these limits
# is refused instead.
_SC_MAX_STEPS=20000
_SC_MAX_FRAMES=300

#######################################
# Count one parse step. Past the step limit or the call depth limit, flag the
# parse as over budget and end the text being read.
# Returns:
#   1 when over budget.
#######################################
_sc_budget() {
    if ((_SC_OVER == 0 && ++_SC_STEPS <= _SC_MAX_STEPS && ${#FUNCNAME[@]} <= _SC_MAX_FRAMES)); then
        return 0
    fi
    _SC_OVER=1
    _SC_POS=${_SC_LEN}
    return 1
}

#######################################
# Make a text the one the readers work on, from its start. ${s:i:n} copies all
# of s, so texts are held in 256-byte chunks: the character at position p is
# ${_SC_CH[p >> 8]:p & 255:1}. Each text gets chunks after those of the texts
# before it, so positions in an enclosing text stay valid.
# Globals:
#   _SC_CH, _SC_NEXT_CHUNK, _SC_LEN, _SC_POS (set)
# Arguments:
#   $1 the text.
#######################################
_sc_load() {
    local i=0 k=${_SC_NEXT_CHUNK} length=${#1}
    _SC_POS=$((k * 256))
    _SC_LEN=$((_SC_POS + length))
    while ((i < length)); do
        _SC_CH[k]=${1:i:256}
        i=$((i + 256)) k=$((k + 1))
    done
    # Lookahead reads up to two characters past the end; set -u needs them set.
    _SC_CH[k]=""
    _SC_NEXT_CHUNK=$((k + 1))
    return 0
}

#######################################
# Parse another text with a reader, then return to the current text and position.
# Arguments:
#   $1 the text: a backtick or heredoc body.
#   $@ after $1: the reader command.
#######################################
_sc_parse_nested() {
    local text=$1
    shift
    local s_len=${_SC_LEN} s_pos=${_SC_POS} s_heredocs=${_SC_HEREDOCS} s_delim=${_SC_IN_DELIM}
    _sc_load "${text}"
    _SC_HEREDOCS=""
    "$@"
    _SC_LEN=${s_len} _SC_POS=${s_pos} _SC_HEREDOCS=${s_heredocs} _SC_IN_DELIM=${s_delim}
    return 0
}

#######################################
# Append the source text from a position up to _SC_POS to the current word.
# Arguments:
#   $1 the start position.
#######################################
_sc_append_source() {
    local p=$1 take
    while ((p < _SC_POS)); do
        take=$((256 - (p & 255)))
        if ((p + take > _SC_POS)); then
            take=$((_SC_POS - p))
        fi
        word+=${_SC_CH[p >> 8]:p & 255:take}
        p=$((p + take))
    done
    return 0
}

#######################################
# Read a $( ), <( ) or ${ } body up to its closing character. Bash reads the
# heredocs opened inside it there; those pending outside wait for a newline outside.
# Arguments:
#   $1 ")" or "}", the closing character.
#######################################
_sc_substitution() {
    local outer=${_SC_HEREDOCS} outer_delim=${_SC_IN_DELIM}
    _SC_HEREDOCS=""
    _sc_list "$1" 0
    _SC_HEREDOCS=${outer}${_SC_HEREDOCS}
    _SC_IN_DELIM=${outer_delim}
    return 0
}

#######################################
# Read a command list from _SC_POS until its terminator or the end of the text.
# Arguments:
#   $1 ")" or "}" to stop at an unmatched closing character, "" to read to the end.
#   $2 1 to discard the commands of this level (array assignment, extglob).
#######################################
_sc_list() {
    local term=$1 drop=$2
    local -a words=()
    local nwords=0 word="" in_word=0 plain=1 assign=0
    local redir=0 hd_strip=0 hdr="" hdr_n=0 case_depth=0 case_pat=0 dbl=0 after_time=0
    local rx=0 coproc=0 brace=0 c n start

    while ((_SC_POS < _SC_LEN)); do
        _sc_budget || break
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}

        if [[ ${dbl} == 1 ]]; then
            n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
            if [[ ${rx} == 1 && ${in_word} == 0 && ${c} != [[:space:]#] ]]; then
                # The operand of =~ is one regular expression: its parentheses nest and its # starts no comment.
                rx=0
                _sc_arith 2
                continue
            fi
            case ${c}${n} in
                '<('* | '>('*) ;;
                '&'* | '|'* | '<'* | '>'* | '('* | ')'*)
                    _sc_word_end
                    if [[ ${dbl} == 1 ]]; then
                        if [[ (${c} == '&' || ${c} == '|') && ${n} == "${c}" ]]; then
                            _SC_POS=$((_SC_POS + 2))
                        else
                            _SC_POS=$((_SC_POS + 1))
                        fi
                        continue
                    fi
                    ;;
                *) ;;
            esac
        fi

        case ${c} in
            ' ' | $'\t')
                _sc_word_end
                _SC_POS=$((_SC_POS + 1))
                ;;
            $'\n')
                _sc_word_end
                _SC_POS=$((_SC_POS + 1))
                if [[ ${hdr} != case && ${case_pat} == 0 ]]; then
                    _sc_cmd_end
                fi
                _sc_heredocs
                ;;
            ';')
                _sc_word_end
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                if [[ ${n} == ';' || ${n} == '&' ]]; then
                    _SC_POS=$((_SC_POS + 2))
                    if [[ ${n} == ';' && ${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1} == '&' ]]; then
                        _SC_POS=$((_SC_POS + 1))
                    fi
                    _sc_cmd_end
                    if ((case_depth > 0)); then
                        case_pat=1
                    fi
                else
                    _SC_POS=$((_SC_POS + 1))
                    if [[ ${case_pat} == 0 ]]; then
                        _sc_cmd_end
                    fi
                fi
                ;;
            '&')
                _sc_word_end
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                if [[ ${n} == '>' ]]; then
                    _SC_POS=$((_SC_POS + 2))
                    if [[ ${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1} == '>' ]]; then
                        _SC_POS=$((_SC_POS + 1))
                    fi
                    redir=1
                else
                    if [[ ${n} == '&' ]]; then
                        _SC_POS=$((_SC_POS + 2))
                    else
                        _SC_POS=$((_SC_POS + 1))
                    fi
                    _sc_cmd_end
                fi
                ;;
            '|')
                _sc_word_end
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                if [[ ${case_pat} == 1 ]]; then
                    _SC_POS=$((_SC_POS + 1))
                elif [[ ${n} == '|' || ${n} == '&' ]]; then
                    _SC_POS=$((_SC_POS + 2))
                    _sc_cmd_end
                else
                    _SC_POS=$((_SC_POS + 1))
                    _sc_cmd_end
                fi
                ;;
            '<' | '>')
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                if [[ ${n} == '(' ]]; then
                    start=${_SC_POS}
                    _SC_POS=$((_SC_POS + 2))
                    _sc_substitution ")"
                    _sc_append_source "${start}"
                    in_word=1 plain=0
                    continue
                fi
                if [[ ${in_word} == 1 && ${plain} == 1 && ${word} =~ ^([0-9]+|\{[A-Za-z_][A-Za-z0-9_]*\})$ ]]; then
                    word="" in_word=0
                else
                    _sc_word_end
                fi
                redir=1
                if [[ ${c} == '<' && ${n} == '<' ]]; then
                    case ${_SC_CH[(_SC_POS + 2) >> 8]:(_SC_POS + 2) & 255:1} in
                        '<') _SC_POS=$((_SC_POS + 3)) ;;
                        '-') _SC_POS=$((_SC_POS + 3)) redir=2 hd_strip=1 _SC_IN_DELIM=1 ;;
                        *) _SC_POS=$((_SC_POS + 2)) redir=2 hd_strip=0 _SC_IN_DELIM=1 ;;
                    esac
                elif [[ ${n} == '>' || ${n} == '&' || ${n} == '|' || (${c} == '<' && ${n} == '>') ]]; then
                    _SC_POS=$((_SC_POS + 2))
                else
                    _SC_POS=$((_SC_POS + 1))
                fi
                ;;
            '(')
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                if [[ ${coproc} == 2 && ${in_word} == 0 ]]; then
                    # The word after coproc was its NAME: a compound command follows.
                    words=() nwords=0 coproc=0
                fi
                if [[ ${case_pat} == 1 && ${in_word} == 0 ]]; then
                    _SC_POS=$((_SC_POS + 1))
                elif [[ ${in_word} == 1 && ${assign} == 1 && ${word} == *= ]]; then
                    # NAME=( ... ) array elements are words, not commands.
                    start=${_SC_POS}
                    _SC_POS=$((_SC_POS + 1))
                    _sc_list ")" 1
                    _sc_append_source "${start}"
                    plain=0
                elif _sc_empty_parens; then
                    # name() or function name (): the body that follows is a command.
                    word="" in_word=0 plain=1 assign=0
                    words=()
                    nwords=0
                elif [[ ${in_word} == 1 ]]; then
                    if [[ ${word} == *[?*+@!] && ! (${word} == '!' && ${nwords} == 0) ]]; then
                        # An extglob group such as @(a|b) is part of the word.
                        start=${_SC_POS}
                        _SC_POS=$((_SC_POS + 1))
                        _sc_list ")" 1
                        _sc_append_source "${start}"
                        plain=0
                    else
                        # A keyword such as if or ! ends at "("; the next pass reads it.
                        _sc_word_end
                    fi
                elif [[ ${n} == '(' && ${nwords} == 0 ]]; then
                    _SC_POS=$((_SC_POS + 2))
                    _sc_arith 0
                elif [[ ${nwords} == 0 ]]; then
                    _SC_POS=$((_SC_POS + 1))
                    _sc_list ")" "${drop}"
                else
                    _SC_POS=$((_SC_POS + 1))
                fi
                ;;
            '}')
                if [[ ${term} == "}" && ${in_word} == 0 && ${nwords} == 0 && ${brace} == 0 ]]; then
                    _SC_POS=$((_SC_POS + 1))
                    return 0
                fi
                word+=${c}
                in_word=1
                _SC_POS=$((_SC_POS + 1))
                ;;
            ')')
                _sc_word_end
                _SC_POS=$((_SC_POS + 1))
                if [[ ${case_pat} == 1 ]]; then
                    case_pat=0
                else
                    _sc_cmd_end
                    if [[ ${term} == ")" ]]; then
                        return 0
                    fi
                fi
                ;;
            '#')
                if [[ ${in_word} == 1 ]]; then
                    word+=${c}
                    _SC_POS=$((_SC_POS + 1))
                else
                    # The newline that ends the comment still ends the command.
                    _sc_read_line
                    if [[ ${_SC_CH[(_SC_POS - 1) >> 8]:(_SC_POS - 1) & 255:1} == $'\n' ]]; then
                        _SC_POS=$((_SC_POS - 1))
                    fi
                fi
                ;;
            "\\")
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                _SC_POS=$((_SC_POS + 2))
                if [[ ${n} != $'\n' ]]; then
                    word+=${n}
                    in_word=1 plain=0
                fi
                ;;
            "'")
                in_word=1 plain=0
                _SC_POS=$((_SC_POS + 1))
                _sc_squote
                ;;
            '"')
                in_word=1 plain=0
                _SC_POS=$((_SC_POS + 1))
                _sc_dquote '"'
                ;;
            '`')
                in_word=1
                _sc_backtick 0
                ;;
            '$')
                in_word=1
                _sc_dollar 0
                ;;
            '=')
                if [[ ${in_word} == 1 && ${plain} == 1 && ${assign} == 0 && ${nwords} == 0 && ${word} =~ ^[A-Za-z_][A-Za-z0-9_]*\+?$ ]]; then
                    assign=1
                fi
                word+=${c}
                in_word=1
                _SC_POS=$((_SC_POS + 1))
                ;;
            *)
                # Copy the run of characters that need no handling in one step.
                n=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255}
                n=${n%%[[:space:]\;\&\|\<\>\(\)\#\\\'\"\`\$=]*}
                if [[ -z ${n} ]]; then
                    n=${c}
                fi
                word+=${n}
                in_word=1
                _SC_POS=$((_SC_POS + ${#n}))
                ;;
        esac
    done

    _sc_word_end
    _sc_cmd_end
    return 0
}

#######################################
# Consume "( )" with optional blanks between, as in a function definition.
# Returns:
#   0 when consumed, 1 when the "(" opens something else.
#######################################
_sc_empty_parens() {
    local p=$((_SC_POS + 1))
    while [[ ${_SC_CH[p >> 8]:p & 255:1} == ' ' || ${_SC_CH[p >> 8]:p & 255:1} == $'\t' ]]; do
        p=$((p + 1))
    done
    if [[ ${_SC_CH[p >> 8]:p & 255:1} == ')' ]]; then
        _SC_POS=$((p + 1))
        return 0
    fi
    return 1
}

#######################################
# Finish the current word of _sc_list and classify it: redirection target,
# heredoc delimiter, keyword, header or pattern word, assignment, or command word.
#######################################
_sc_word_end() {
    if [[ ${in_word} == 0 ]]; then
        return 0
    fi
    local w=${word} wplain=${plain} wassign=${assign} cp=${coproc}
    word="" in_word=0 plain=1 assign=0 coproc=0

    if [[ ${redir} == 2 ]]; then
        redir=0 _SC_IN_DELIM=0
        _SC_HEREDOCS+="${hd_strip}${wplain}${w}"$'\n'
        return 0
    fi
    if [[ ${redir} == 1 ]]; then
        redir=0
        return 0
    fi
    if [[ ${dbl} == 1 ]]; then
        if [[ ${wplain} == 1 && ${w} == "]]" ]]; then
            dbl=0
        elif [[ ${wplain} == 1 && ${w} == "=~" ]]; then
            rx=1
        fi
        return 0
    fi
    if [[ ${case_pat} == 1 ]]; then
        if [[ ${wplain} == 1 && ${w} == "esac" ]]; then
            case_pat=0
            case_depth=$((case_depth - 1))
        fi
        return 0
    fi
    case ${hdr} in
        'case')
            hdr_n=$((hdr_n + 1))
            if [[ ${hdr_n} -ge 2 && ${wplain} == 1 && ${w} == "in" ]]; then
                hdr="" case_pat=1 case_depth=$((case_depth + 1))
            fi
            return 0
            ;;
        'for')
            hdr_n=$((hdr_n + 1))
            if [[ ${hdr_n} == 2 && ${wplain} == 1 && ${w} == "do" ]]; then
                hdr=""
            fi
            return 0
            ;;
        'function')
            hdr=""
            return 0
            ;;
        *) ;;
    esac
    # A compound command after the first word of a coproc makes that word its NAME.
    if [[ ${cp} == 2 && ${wplain} == 1 ]]; then
        case ${w} in
            '{' | 'if' | 'while' | 'until' | 'for' | 'select' | 'case' | '[[') words=() nwords=0 ;;
            *) ;;
        esac
    fi
    if [[ ${nwords} == 0 && ${wassign} == 1 ]]; then
        return 0
    fi
    if [[ ${nwords} == 0 && ${wplain} == 1 ]]; then
        if [[ ${after_time} == 1 && ${w} == -p ]]; then
            after_time=2
            return 0
        fi
        if [[ ${after_time} -gt 0 && ${w} == -- ]]; then
            after_time=0
            return 0
        fi
        after_time=0
        case ${w} in
            'if' | 'then' | 'elif' | 'else' | 'do' | 'while' | 'until' | 'fi' | 'done' | '!')
                return 0
                ;;
            '{') brace=$((brace + 1)); return 0 ;;
            '}')
                if ((brace > 0)); then
                    brace=$((brace - 1))
                fi
                return 0
                ;;
            'coproc') coproc=1; return 0 ;;
            'time')
                after_time=1
                return 0
                ;;
            'esac')
                if ((case_depth > 0)); then
                    case_depth=$((case_depth - 1))
                fi
                return 0
                ;;
            'for' | 'select')
                hdr=for hdr_n=0
                return 0
                ;;
            'case')
                hdr=case hdr_n=0
                return 0
                ;;
            'function')
                hdr=function
                return 0
                ;;
            '[[')
                dbl=1
                return 0
                ;;
            *) ;;
        esac
    fi
    words[nwords]=${w}
    nwords=$((nwords + 1))
    if [[ ${cp} == 1 ]]; then
        coproc=2
    fi
    return 0
}

#######################################
# End the current simple command of _sc_list and record it unless discarded or
# read inside a heredoc delimiter, whose substitutions bash does not run.
#######################################
_sc_cmd_end() {
    if [[ ${nwords} -gt 0 && ${drop} == 0 && ${_SC_IN_DELIM} == 0 ]]; then
        local i=0 base=${#SHELL_CMD_WORDS[@]}
        SHELL_CMD_START[${#SHELL_CMD_START[@]}]=${base}
        SHELL_CMD_COUNT[${#SHELL_CMD_COUNT[@]}]=${nwords}
        while ((i < nwords)); do
            SHELL_CMD_WORDS[base + i]=${words[i]}
            i=$((i + 1))
        done
    fi
    words=()
    nwords=0 redir=0 dbl=0 after_time=0 rx=0 coproc=0 _SC_IN_DELIM=0
    if [[ ${hdr} == for || ${hdr} == function ]]; then
        hdr=""
    fi
    return 0
}

#######################################
# Skip the bodies of the heredocs opened on the line that just ended. Unquoted
# bodies run their substitutions, so those are parsed like double-quoted text.
# Bash joins backslash-newline lines of an unquoted body before it compares
# a line with the delimiter.
#######################################
_sc_heredocs() {
    local spec strip expand delim line raw body word="" in_word=0 plain=0
    while [[ -n ${_SC_HEREDOCS} ]]; do
        spec=${_SC_HEREDOCS%%$'\n'*}
        _SC_HEREDOCS=${_SC_HEREDOCS#*$'\n'}
        strip=${spec:0:1} expand=${spec:1:1} delim=${spec:2}
        body=""
        while ((_SC_POS < _SC_LEN)); do
            _sc_read_line
            line=${_SC_LINE} raw=${_SC_LINE}
            # A trailing backslash run of odd length escapes the newline.
            while [[ ${expand} == 1 && ${line//\\\\/} == *\\ ]] && ((_SC_POS < _SC_LEN)); do
                _sc_read_line
                line=${line%\\}${_SC_LINE} raw+=$'\n'${_SC_LINE}
            done
            if [[ ${strip} == 1 ]]; then
                while [[ ${line} == $'\t'* ]]; do
                    line=${line#$'\t'}
                done
            fi
            if [[ ${line} == "${delim}" ]]; then
                break
            fi
            body+=${raw}$'\n'
        done
        if [[ ${expand} == 1 && -n ${body} ]]; then
            _sc_parse_nested "${body}" _sc_dquote ""
        fi
    done
    return 0
}

#######################################
# Append single-quoted text after the opening quote to the current word.
#######################################
_sc_squote() {
    local chunk text
    while ((_SC_POS < _SC_LEN)); do
        chunk=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255}
        text=${chunk%%\'*}
        word+=${text}
        _SC_POS=$((_SC_POS + ${#text}))
        if ((${#text} < ${#chunk})); then
            _SC_POS=$((_SC_POS + 1))
            return 0
        fi
    done
    return 0
}

#######################################
# Set _SC_LINE to the text from _SC_POS up to the next newline and move past it.
#######################################
_sc_read_line() {
    local chunk part
    _SC_LINE=""
    while ((_SC_POS < _SC_LEN)); do
        chunk=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255}
        part=${chunk%%$'\n'*}
        _SC_LINE+=${part}
        _SC_POS=$((_SC_POS + ${#part}))
        if ((${#part} < ${#chunk})); then
            _SC_POS=$((_SC_POS + 1))
            return 0
        fi
    done
    return 0
}

#######################################
# Append double-quoted text after the opening quote to the current word and
# parse the substitutions in it.
# Arguments:
#   $1 the closing quote, '"' or "'", or "" to read to the end (heredoc body).
#######################################
_sc_dquote() {
    local end=$1 c n
    while ((_SC_POS < _SC_LEN)); do
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
        case ${c} in
            '"' | "'")
                _SC_POS=$((_SC_POS + 1))
                if [[ -n ${end} && ${c} == "${end}" ]]; then
                    return 0
                fi
                word+=${c}
                ;;
            "\\")
                n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
                case ${n} in
                    $'\n')
                        _SC_POS=$((_SC_POS + 2))
                        ;;
                    '$' | '`' | '"' | "\\")
                        word+=${n}
                        _SC_POS=$((_SC_POS + 2))
                        ;;
                    *)
                        word+=${c}
                        _SC_POS=$((_SC_POS + 1))
                        ;;
                esac
                ;;
            '$') _sc_dollar 1 ;;
            '`') _sc_backtick 1 ;;
            *)
                n=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255}
                n=${n%%[\"\\\$\`]*}
                word+=${n}
                _SC_POS=$((_SC_POS + ${#n}))
                ;;
        esac
    done
    return 0
}

#######################################
# Handle the "$" at _SC_POS: substitutions are parsed, the source text of any
# expansion is appended to the current word.
# Arguments:
#   $1 1 inside double quotes, where $'...' and $"..." are not special.
#######################################
_sc_dollar() {
    _sc_budget || return 0
    local dq=$1 start=${_SC_POS} n
    n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
    case ${n} in
        '(')
            if [[ ${_SC_CH[(_SC_POS + 2) >> 8]:(_SC_POS + 2) & 255:1} == '(' ]]; then
                _SC_POS=$((_SC_POS + 3))
                _sc_arith 1
            else
                _SC_POS=$((_SC_POS + 2))
                _sc_substitution ")"
            fi
            _sc_append_source "${start}"
            ;;
        '{')
            # Bash 5.3 ${ list; } and ${| list; } run a command list.
            n=${_SC_CH[(_SC_POS + 2) >> 8]:(_SC_POS + 2) & 255:1}
            _SC_POS=$((_SC_POS + 2))
            case ${n} in
                '|') _SC_POS=$((_SC_POS + 1)); _sc_substitution "}" ;;
                ' ' | $'\t' | $'\n') _sc_substitution "}" ;;
                *) _sc_brace "${dq}" ;;
            esac
            _sc_append_source "${start}"
            ;;
        "'")
            if [[ ${dq} == 1 ]]; then
                word+='$'
                _SC_POS=$((_SC_POS + 1))
            else
                _SC_POS=$((_SC_POS + 2))
                plain=0
                _sc_ansi_c
            fi
            ;;
        '"')
            if [[ ${dq} == 1 ]]; then
                word+='$'
                _SC_POS=$((_SC_POS + 1))
            else
                _SC_POS=$((_SC_POS + 2))
                plain=0
                _sc_dquote '"'
            fi
            ;;
        *)
            word+='$'
            _SC_POS=$((_SC_POS + 1))
            ;;
    esac
    return 0
}

#######################################
# Append $'...' text after the opening quote to the current word, with the
# backslash escapes decoded as bash does, so $'\x67h' is gh. Text from a NUL on
# is dropped, as bash drops it; a code point of 128 or more becomes "?", as no
# command word the hook compares against has one.
#######################################
_sc_ansi_c() {
    local c n digits base max val hex ch nul=0
    while ((_SC_POS < _SC_LEN)); do
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
        _SC_POS=$((_SC_POS + 1))
        if [[ ${c} == "'" ]]; then
            return 0
        fi
        ch=${c} val="" base=0 max=0 digits=""
        if [[ ${c} == "\\" ]]; then
            n=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
            _SC_POS=$((_SC_POS + 1))
            ch=${c}${n}
            case ${n} in
                a | b | f | n | r | t | v) printf -v ch '%b' "\\${n}" ;;
                e | E) ch=$'\033' ;;
                "\\" | "'" | '"' | '?') ch=${n} ;;
                [0-7]) base=8 max=3 digits=${n} ;;
                x) base=16 max=2 ;;
                u) base=16 max=4 ;;
                U) base=16 max=8 ;;
                c)
                    n=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
                    if [[ -n ${n} && ${n} != "'" ]]; then
                        _SC_POS=$((_SC_POS + 1))
                        printf -v val '%d' "'${n}"
                        val=$((val & 31))
                    fi
                    ;;
                *) ;;
            esac
            while ((base > 0 && ${#digits} < max)); do
                n=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
                case ${base}${n} in
                    8[0-7] | 16[0-9a-fA-F]) ;;
                    *) break ;;
                esac
                digits+=${n}
                _SC_POS=$((_SC_POS + 1))
            done
            if ((base > 0)) && [[ -n ${digits} ]]; then
                val=$((${base}#${digits}))
                if ((max <= 3)); then
                    val=$((val & 255))
                fi
            fi
            if [[ -n ${val} ]]; then
                if ((val == 0)); then
                    nul=1
                elif ((val < 128)); then
                    printf -v hex '%02x' "${val}"
                    printf -v ch '%b' "\\x${hex}"
                else
                    ch='?'
                fi
            fi
        fi
        if ((nul == 0)); then
            word+=${ch}
        fi
    done
    return 0
}

#######################################
# Read a backtick substitution starting at _SC_POS and parse its commands.
# Arguments:
#   $1 1 inside double quotes, where \" is unescaped too.
#######################################
_sc_backtick() {
    local dq=$1 start=${_SC_POS} c n inner=""
    _SC_POS=$((_SC_POS + 1))
    while ((_SC_POS < _SC_LEN)); do
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
        if [[ ${c} == '`' ]]; then
            _SC_POS=$((_SC_POS + 1))
            break
        fi
        if [[ ${c} == "\\" ]]; then
            n=${_SC_CH[(_SC_POS + 1) >> 8]:(_SC_POS + 1) & 255:1}
            if [[ ${n} == '`' || ${n} == '$' || ${n} == "\\" || (${dq} == 1 && ${n} == '"') ]]; then
                c=${n}
                _SC_POS=$((_SC_POS + 1))
            fi
        fi
        inner+=${c}
        _SC_POS=$((_SC_POS + 1))
    done
    _sc_append_source "${start}"
    _sc_parse_nested "${inner}" _sc_list "" 0
    return 0
}

#######################################
# Skip an arithmetic expression after "((" or "$((" up to its closing "))",
# parsing the substitutions in it. A ")" that no ")" follows ends it as
# nested parentheses instead, which bash reads as a subshell or substitution.
# Also reads the operand of =~, a parenthesis-balanced word, up to the blank or
# unmatched ")" that ends it.
# Arguments:
#   $1 1 after "$((" (a substitution), 0 after "((" (a subshell), 2 for the
#      operand of =~.
#######################################
_sc_arith() {
    local sub=$1 from=${_SC_POS} depth=0 c word="" in_word=0 plain=0
    while ((_SC_POS < _SC_LEN)); do
        _sc_budget || break
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
        case ${c} in
            '(')
                depth=$((depth + 1))
                _SC_POS=$((_SC_POS + 1))
                ;;
            ' ' | $'\t' | $'\n')
                if ((sub == 2 && depth == 0)); then
                    return 0
                fi
                _SC_POS=$((_SC_POS + 1))
                ;;
            ')')
                if ((sub == 2 && depth == 0)); then
                    return 0
                fi
                _SC_POS=$((_SC_POS + 1))
                if ((depth == 0)); then
                    if [[ ${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1} == ')' ]]; then
                        _SC_POS=$((_SC_POS + 1))
                        return 0
                    fi
                    _SC_POS=$((from - 1))
                    if [[ ${sub} == 1 ]]; then
                        _sc_substitution ")"
                    else
                        _sc_list ")" "${drop}"
                    fi
                    return 0
                fi
                depth=$((depth - 1))
                ;;
            "'")
                _SC_POS=$((_SC_POS + 1))
                _sc_squote
                ;;
            '"')
                _SC_POS=$((_SC_POS + 1))
                _sc_dquote '"'
                ;;
            "\\") _SC_POS=$((_SC_POS + 2)) ;;
            '$') _sc_dollar 0 ;;
            '`') _sc_backtick 0 ;;
            *) _SC_POS=$((_SC_POS + 1)) ;;
        esac
    done
    return 0
}

#######################################
# Skip a parameter expansion after "${" up to its closing brace, parsing the
# substitutions in it. Single quotes pair for finding the closing brace even
# inside double quotes, and substitutions inside them still run.
# Arguments:
#   $1 1 inside double quotes.
#######################################
_sc_brace() {
    local dq=$1 c word="" in_word=0 plain=0
    while ((_SC_POS < _SC_LEN)); do
        c=${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1}
        case ${c} in
            '}')
                _SC_POS=$((_SC_POS + 1))
                return 0
                ;;
            "'")
                _SC_POS=$((_SC_POS + 1))
                if [[ ${dq} == 1 ]]; then
                    _sc_dquote "'"
                else
                    _sc_squote
                fi
                ;;
            '<' | '>')
                _SC_POS=$((_SC_POS + 1))
                if [[ ${dq} == 0 && ${_SC_CH[_SC_POS >> 8]:_SC_POS & 255:1} == '(' ]]; then
                    _SC_POS=$((_SC_POS + 1))
                    _sc_substitution ")"
                fi
                ;;
            '"')
                _SC_POS=$((_SC_POS + 1))
                _sc_dquote '"'
                ;;
            "\\") _SC_POS=$((_SC_POS + 2)) ;;
            '$') _sc_dollar "${dq}" ;;
            '`') _sc_backtick "${dq}" ;;
            *) _SC_POS=$((_SC_POS + 1)) ;;
        esac
    done
    return 0
}
