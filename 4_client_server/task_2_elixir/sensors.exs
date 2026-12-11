defmodule SensorBroker do
  use GenServer
  @sensors ["temperature", "humidity", "pressure"]

  def start(seed, interval), do: GenServer.start_link(__MODULE__, {seed, interval}, name: __MODULE__)
  def register(socket), do: GenServer.call(__MODULE__, {:register, self(), socket})
  def command(line), do: GenServer.call(__MODULE__, {:command, self(), line})

  @impl true
  def init({seed, interval}) do
    Process.send_after(self(), :tick, interval)
    {:ok, %{seed: seed, interval: interval, sequence: 0, clients: %{}}}
  end

  @impl true
  def handle_call({:register, pid, socket}, _from, state) do
    ref = Process.monitor(pid)
    client = %{socket: socket, subscriptions: MapSet.new(), ref: ref}
    {:reply, :ok, put_in(state, [:clients, pid], client)}
  end

  def handle_call({:command, pid, line}, _from, state) do
    client = Map.fetch!(state.clients, pid)
    {response, subscriptions, action} = parse(line, client.subscriptions)
    result = :gen_tcp.send(client.socket, response <> "\n")
    if action == :quit or result != :ok do
      Process.demonitor(client.ref, [:flush])
      {:reply, :close, %{state | clients: Map.delete(state.clients, pid)}}
    else
      {:reply, :continue, put_in(state, [:clients, pid, :subscriptions], subscriptions)}
    end
  end

  defp parse(line, subscriptions) do
    if String.valid?(line) do
      case String.split(line) do
        ["LIST"] -> {"OK SENSORS " <> Enum.join(@sensors, " "), subscriptions, :continue}
        ["SUB", sensor] when sensor in @sensors ->
          {"OK SUB " <> sensor, MapSet.put(subscriptions, sensor), :continue}
        ["UNSUB", sensor] when sensor in @sensors ->
          {"OK UNSUB " <> sensor, MapSet.delete(subscriptions, sensor), :continue}
        [verb, _] when verb in ["SUB", "UNSUB"] -> {"ERR SENSOR", subscriptions, :continue}
        ["QUIT"] -> {"BYE", subscriptions, :quit}
        [verb | _] when verb in ["SUB", "UNSUB", "LIST", "QUIT"] ->
          {"ERR FORMAT", subscriptions, :continue}
        _ -> {"ERR COMMAND", subscriptions, :continue}
      end
    else
      {"ERR FORMAT", subscriptions, :continue}
    end
  end

  @impl true
  def handle_info(:tick, state) do
    # One deterministic LCG step per sensor, always in the same order.
    {values, seed} = Enum.map_reduce(@sensors, state.seed, fn sensor, seed ->
      next = rem(seed * 1_103_515_245 + 12_345, 2_147_483_648)
      value = case sensor do
        "temperature" -> 1500 + rem(next, 2001)
        "humidity" -> 3000 + rem(next, 5001)
        "pressure" -> 98_000 + rem(next, 5001)
      end
      {{sensor, value}, next}
    end)
    sequence = state.sequence + 1
    clients = Enum.reduce(state.clients, %{}, fn {pid, client}, remaining ->
      success = Enum.reduce_while(values, true, fn {sensor, value}, _ ->
        if MapSet.member?(client.subscriptions, sensor) do
          if :gen_tcp.send(client.socket, "DATA #{sensor} #{sequence} #{value}\n") == :ok,
            do: {:cont, true}, else: {:halt, false}
        else
          {:cont, true}
        end
      end)
      if success do
        Map.put(remaining, pid, client)
      else
        Process.demonitor(client.ref, [:flush])
        Process.exit(pid, :shutdown)
        remaining
      end
    end)
    Process.send_after(self(), :tick, state.interval)
    {:noreply, %{state | seed: seed, sequence: sequence, clients: clients}}
  end

  def handle_info({:DOWN, ref, :process, pid, _}, state) do
    case Map.get(state.clients, pid) do
      %{ref: ^ref} -> {:noreply, %{state | clients: Map.delete(state.clients, pid)}}
      _ -> {:noreply, state}
    end
  end
end

defmodule SensorApp do
  defp integer(text, low, high) do
    case Integer.parse(text) do
      {value, ""} when value >= low and value <= high -> value
      _ -> raise ArgumentError, "Numeric argument is outside its allowed range"
    end
  end

  defp options, do: [:binary, packet: :line, packet_size: 4096, active: false,
                     send_timeout: 2000, send_timeout_close: true]

  def server(port, seed, interval) do
    {:ok, _} = SensorBroker.start(seed, interval)
    {:ok, listener} = :gen_tcp.listen(port, [{:ip, {127, 0, 0, 1}}, {:reuseaddr, true} | options()])
    IO.puts("Sensor server: 127.0.0.1:#{port}, seed=#{seed}, interval=#{interval}ms")
    accept(listener)
  end

  defp accept(listener) do
    {:ok, socket} = :gen_tcp.accept(listener)
    pid = spawn(fn ->
      receive do
        {:socket, owned} ->
          SensorBroker.register(owned)
          try do
            session(owned)
          after
            :gen_tcp.close(owned)
          end
      end
    end)
    :ok = :gen_tcp.controlling_process(socket, pid)
    send(pid, {:socket, socket})
    accept(listener)
  end

  defp session(socket) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, line} -> if SensorBroker.command(line) == :continue, do: session(socket)
      {:error, _} -> :ok
    end
  end

  def client(host, port) do
    {:ok, socket} = :gen_tcp.connect(String.to_charlist(host), port, options(), 5000)
    # Input is independent of network receive, so DATA is shown while typing.
    input = spawn(fn -> input_loop(socket) end)
    try do
      IO.puts("Connected. Commands: LIST, SUB sensor, UNSUB sensor, QUIT")
      receive_loop(socket)
    after
      :gen_tcp.close(socket)
      Process.exit(input, :kill)
    end
  end

  defp input_loop(socket) do
    case IO.gets("") do
      :eof -> :gen_tcp.shutdown(socket, :write)
      {:error, _} -> :gen_tcp.shutdown(socket, :write)
      line ->
        case :gen_tcp.send(socket, line) do
          :ok -> if String.trim(line) != "QUIT", do: input_loop(socket)
          {:error, _} -> :ok
        end
    end
  end

  defp receive_loop(socket) do
    case :gen_tcp.recv(socket, 0) do
      {:ok, line} ->
        IO.write(line)
        if String.trim(line) != "BYE", do: receive_loop(socket)
      {:error, :closed} -> IO.puts("Disconnected.")
      {:error, reason} -> raise "Receive error: #{inspect(reason)}"
    end
  end

  def main(args) do
    case args do
      ["server", port, seed, interval] ->
        server(integer(port, 1, 65535), integer(seed, 0, 2_147_483_647), integer(interval, 10, 60_000))
      ["client", host, port] -> client(host, integer(port, 1, 65535))
      ["--help"] -> IO.puts("Usage: elixir sensors.exs server <port> <seed> <interval_ms>\n       elixir sensors.exs client <host> <port>")
      _ -> raise ArgumentError, "Use server <port> <seed> <interval_ms> or client <host> <port>"
    end
  end
end

try do
  SensorApp.main(System.argv())
rescue
  error -> IO.puts(:stderr, "Error: #{Exception.message(error)}"); System.halt(2)
end
