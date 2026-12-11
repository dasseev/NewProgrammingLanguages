#!/usr/bin/env escript
%% -*- coding: utf-8 -*-
-mode(compile).

main(Args) ->
    try run(Args)
    catch
        error:{badmatch, {error, Reason}} -> fail(Reason);
        error:badarg -> fail("Invalid numeric argument");
        throw:Message -> fail(Message)
    end.

fail(Message) -> io:format(standard_error, "Error: ~p~n", [Message]), halt(2).

run(["--help"]) -> usage();
run(["server", PortText]) -> server(port(PortText));
run(["client", Host, PortText]) ->
    {ok, Socket} = gen_tcp:connect(Host, port(PortText), socket_options(), 5000),
    io:format("Connected. Commands: QUOTE weight_g length_cm width_cm height_cm, QUIT~n"),
    try client(Socket) after gen_tcp:close(Socket) end;
run(_) -> usage(), throw("Wrong arguments").

usage() ->
    io:format("Usage: escript delivery.escript server <port>~n"
              "       escript delivery.escript client <host> <port>~n").

decimal(Text) ->
    case Text =/= [] andalso lists:all(fun(C) -> C >= $0 andalso C =< $9 end, Text) of
        true -> {ok, list_to_integer(Text)};
        false -> error
    end.

port(Text) ->
    case decimal(Text) of
        {ok, Value} when Value >= 1, Value =< 65535 -> Value;
        _ -> throw("Port must be from 1 to 65535")
    end.

socket_options() ->
    [binary, {packet, line}, {packet_size, 4096}, {active, false},
     {send_timeout, 5000}, {send_timeout_close, true}].

server(Port) ->
    {ok, Listener} = gen_tcp:listen(Port,
        [{ip, {127,0,0,1}}, {reuseaddr, true} | socket_options()]),
    io:format("Delivery server: 127.0.0.1:~B~n", [Port]),
    try accept_loop(Listener) after gen_tcp:close(Listener) end.

accept_loop(Listener) ->
    {ok, Socket} = gen_tcp:accept(Listener),
    Worker = spawn(fun() ->
        receive {serve, OwnedSocket} ->
            try serve(OwnedSocket) after gen_tcp:close(OwnedSocket) end
        end
    end),
    case gen_tcp:controlling_process(Socket, Worker) of
        ok -> Worker ! {serve, Socket};
        {error, _} -> gen_tcp:close(Socket), exit(Worker, kill)
    end,
    accept_loop(Listener).

serve(Socket) ->
    case gen_tcp:recv(Socket, 0) of
        {ok, Line} ->
            case request(Line) of
                quit -> gen_tcp:send(Socket, <<"BYE\n">>);
                Response ->
                    case gen_tcp:send(Socket, Response) of
                        ok -> serve(Socket);
                        {error, _} -> ok
                    end
            end;
        {error, _} -> ok
    end.

request(Line) ->
    case unicode:characters_to_list(Line, utf8) of
        Text when is_list(Text) -> dispatch(string:lexemes(Text, " \t\r\n"));
        _ -> <<"ERR FORMAT\n">>
    end.

dispatch(["QUIT"]) -> quit;
dispatch(["QUOTE", Weight, Length, Width, Height]) ->
    Values = [decimal(Value) || Value <- [Weight, Length, Width, Height]],
    case Values of
        [{ok, W}, {ok, L}, {ok, B}, {ok, H}]
            when W >= 1, W =< 50000, L >= 1, L =< 200,
                 B >= 1, B =< 200, H >= 1, H =< 200 ->
            % Volume/5000 kg; compare in units of 1/5000 kg.
            Billable = (max(W * 5, L * B * H) + 4999) div 5000,
            io_lib:format("OK ~B ~B~n", [Billable, 200 + 50 * Billable]);
        _ ->
            case lists:member(error, Values) of
                true -> <<"ERR FORMAT\n">>;
                false -> <<"ERR RANGE\n">>
            end
    end;
dispatch(["QUOTE" | _]) -> <<"ERR FORMAT\n">>;
dispatch(["QUIT" | _]) -> <<"ERR FORMAT\n">>;
dispatch(_) -> <<"ERR COMMAND\n">>.

client(Socket) ->
    case io:get_line("> ") of
        eof -> ok;
        {error, Reason} -> throw(Reason);
        Line ->
            ok = gen_tcp:send(Socket, unicode:characters_to_binary(Line)),
            case gen_tcp:recv(Socket, 0, 10000) of
                {ok, Reply} ->
                    io:put_chars(Reply),
                    case Reply of <<"BYE\n">> -> ok; _ -> client(Socket) end;
                {error, closed} -> io:format("Server disconnected.~n");
                {error, Reason} -> throw(Reason)
            end
    end.
