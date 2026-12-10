:- encoding(utf8).
:- use_module(library(lists)).
:- initialization(main, main).

read_row(Stream, Row) :-
    get_code(Stream, Code),
    ( Code =:= -1 -> Row = end_of_file
    ; read_to_newline(Stream, Code, Codes),
      ( reverse(Codes, [13|Reversed]) -> reverse(Reversed, Row) ; Row = Codes )
    ).

read_to_newline(_, Code, []) :- (Code =:= -1 ; Code =:= 10), !.
read_to_newline(Stream, Code, [Code|Rest]) :-
    get_code(Stream, Next), read_to_newline(Stream, Next, Rest).

read_rows(Stream, Rows) :-
    read_row(Stream, Line),
    ( Line == end_of_file -> Rows = []
    ; Rows = [Line|Rest], read_rows(Stream, Rest)
    ).

same_width([], _).
same_width([Row|Rows], Width) :-
    length(Row, Width), same_width(Rows, Width).

load_grid(File, Grid, Height, Width) :-
    setup_call_cleanup(open(File, read, Stream, [encoding(utf8)]),
                       read_rows(Stream, Grid), close(Stream)),
    ( Grid = [First|Rest], First = [_|_],
      length(First, Width), same_width(Rest, Width)
    -> length(Grid, Height)
    ; throw(input_error('Grid must be nonempty and rectangular.'))
    ).

neighbor(R, C, Height, Width, NR, NC) :-
    ( NR is R+1, NC = C
    ; NR = R, NC is C+1
    ; NR is R-1, NC = C
    ; NR = R, NC is C-1
    ),
    NR >= 1, NR =< Height, NC >= 1, NC =< Width.

walk(Grid, Height, Width, [Letter|Letters], R, C, Visited, [R-C|Path]) :-
    nth1(R, Grid, Row), nth1(C, Row, Letter),
    \+ memberchk(R-C, Visited),
    ( Letters = [] -> Path = []
    ; neighbor(R, C, Height, Width, NR, NC),
      walk(Grid, Height, Width, Letters, NR, NC, [R-C|Visited], Path)
    ).

word_path(Grid, Height, Width, Letters, Path) :-
    length(Letters, Length), Length =< Height*Width,
    between(1, Height, R), between(1, Width, C),
    walk(Grid, Height, Width, Letters, R, C, [], Path).

print_path([]).
print_path([R-C|Rest]) :-
    format('~d ~d~n', [R,C]), print_path(Rest).

run :-
    current_prolog_flag(argv, Args),
    ( Args = ['--help'] ->
        writeln('Usage: swipl -q -s main.pl -- <grid.txt> <word>')
    ; Args = [File, Word] ->
        atom_codes(Word, Letters),
        ( Letters = [] -> throw(input_error('The word must not be empty.')) ; true ),
        load_grid(File, Grid, Height, Width),
        format('Grid: ~d x ~d~nWord: ~w~n', [Height, Width, Word]),
        ( once(word_path(Grid, Height, Width, Letters, Path)) ->
            writeln('FOUND'), writeln('Path:'), print_path(Path)
        ; writeln('NOT_FOUND')
        )
    ; throw(input_error('Usage: swipl -q -s main.pl -- <grid.txt> <word>'))
    ).

report_error(input_error(Message)) :- !,
    format(user_error, 'Error: ~w~n', [Message]), halt(2).
report_error(Error) :-
    message_to_string(Error, Message),
    format(user_error, 'Error: ~w~n', [Message]), halt(2).

configure_output(Stream) :-
    % The native Windows console uses wchar_t; keep its Unicode encoding.
    ( stream_property(Stream, encoding(wchar_t)) -> true
    ; set_stream(Stream, encoding(utf8))
    ).

main :-
    configure_output(user_output),
    configure_output(user_error),
    catch(run, Error, report_error(Error)), halt(0).
