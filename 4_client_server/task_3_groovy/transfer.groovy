import java.net.ServerSocket
import java.net.Socket
import java.net.InetSocketAddress
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.util.concurrent.Executors

class FileTransfer {
    static int port(String value) {
        if (!(value ==~ /[0-9]+/)) throw new IllegalArgumentException('Port must be an integer')
        long parsed = Long.parseLong(value)
        if (parsed < 1 || parsed > 65535) throw new IllegalArgumentException('Port must be from 1 to 65535')
        (int) parsed
    }

    // Read only the header, without consuming bytes belonging to the file.
    static String readLine(InputStream input, int limit = 128) {
        ByteArrayOutputStream line = new ByteArrayOutputStream()
        while (true) {
            int value = input.read()
            if (value == -1) throw new EOFException('Connection closed before a complete header')
            if (value == 10) return line.toString('US-ASCII').replaceAll(/\r$/, '')
            if (value > 127 || line.size() >= limit) throw new IOException('Invalid or oversized header')
            line.write(value)
        }
    }

    static void sendLine(OutputStream output, String line) {
        output.write((line + '\n').getBytes(StandardCharsets.US_ASCII))
        output.flush()
    }

    static void serve(Socket socket, byte[] snapshot) {
        socket.withCloseable { connection ->
            connection.soTimeout = 10000
            InputStream input = new BufferedInputStream(connection.inputStream)
            OutputStream output = new BufferedOutputStream(connection.outputStream)
            String request = readLine(input)
            if (!(request ==~ /GET [0-9]+/)) {
                sendLine(output, 'ERR FORMAT')
                return
            }
            long offset
            try { offset = Long.parseLong(request.substring(4)) }
            catch (NumberFormatException ignored) { sendLine(output, 'ERR RANGE'); return }
            if (offset > snapshot.length) { sendLine(output, 'ERR RANGE'); return }
            sendLine(output, 'OK ' + snapshot.length)
            int position = (int) offset
            while (position < snapshot.length) {
                int count = Math.min(8192, snapshot.length - position)
                output.write(snapshot, position, count)
                position += count
            }
            output.flush()
        }
    }

    static void server(Path file, int port) {
        if (!Files.isRegularFile(file)) throw new IllegalArgumentException('Source must be a regular file')
        // Freeze the source for the lifetime of this server, including all retries.
        byte[] snapshot = Files.readAllBytes(file)
        ServerSocket listener = new ServerSocket()
        listener.reuseAddress = true
        listener.bind(new InetSocketAddress('127.0.0.1', port))
        def workers = Executors.newCachedThreadPool()
        println "File server: 127.0.0.1:${port}, snapshot=${snapshot.length} bytes"
        try {
            while (true) {
                Socket accepted = listener.accept()
                workers.execute({
                    try { serve(accepted, snapshot) }
                    catch (IOException ignored) { accepted.close() }
                } as Runnable)
            }
        } finally {
            listener.close()
            workers.shutdownNow()
        }
    }

    static int client(String host, int port, Path target, Long stopAfter) {
        if (Files.exists(target) || Files.isSymbolicLink(target))
            throw new IllegalArgumentException('Output already exists; choose a new name')
        Path part = Paths.get(target.toString() + '.part')
        if (Files.isSymbolicLink(part) || (Files.exists(part) && !Files.isRegularFile(part)))
            throw new IllegalArgumentException('The .part path must be a regular file')
        long received = 0
        try {
            new RandomAccessFile(part.toFile(), 'rw').withCloseable { output ->
                def lock = output.channel.tryLock()
                if (lock == null) throw new IOException('Another client is writing this .part file')
                try {
                    long offset = output.length()
                    new Socket().withCloseable { socket ->
                        socket.connect(new InetSocketAddress(host, port), 5000)
                        socket.soTimeout = 10000
                        InputStream input = new BufferedInputStream(socket.inputStream)
                        sendLine(socket.outputStream, 'GET ' + offset)
                        String response = readLine(input)
                        if (!(response ==~ /OK [0-9]+/))
                            throw new IllegalArgumentException('Server response: ' + response)
                        long total = Long.parseLong(response.substring(3))
                        if (offset > total) throw new IllegalArgumentException('Partial file is larger than the server file')
                        println "Resume offset: ${offset}; total size: ${total}"
                        output.seek(offset)
                        byte[] buffer = new byte[8192]
                        long remaining = total - offset
                        while (remaining > 0) {
                            if (stopAfter != null && received >= stopAfter)
                                throw new IOException('Demonstration: connection interrupted at the requested limit')
                            long allowed = stopAfter == null ? remaining : Math.min(remaining, stopAfter - received)
                            int count = input.read(buffer, 0, (int) Math.min(buffer.length, allowed))
                            if (count == -1) throw new EOFException('Connection interrupted before the complete file')
                            output.write(buffer, 0, count)
                            received += count
                            remaining -= count
                        }
                        if (input.read() != -1) throw new IOException('Server sent more bytes than announced')
                        output.getFD().sync()
                    }
                } finally { lock.release() }
            }
            // No replacement of an existing result, even if it appeared during download.
            Files.move(part, target)
            println "Completed: ${target}; new bytes received: ${received}; final size: ${Files.size(target)}"
            return 0
        } catch (IOException error) {
            println "Interrupted: ${error.message}"
            println "Partial file preserved: ${part}; new bytes received: ${received}. Run the client again to resume."
            return 1
        }
    }

    static int main(String[] args) {
        if (args.length == 1 && args[0] == '--help') {
            println 'Usage: groovy transfer.groovy server <source> <port>'
            println '       groovy transfer.groovy client <host> <port> <output> [stop_after_new_bytes]'
            return 0
        }
        if (args.length == 3 && args[0] == 'server') {
            server(Paths.get(args[1]), port(args[2])); return 0
        }
        if (args.length in [4, 5] && args[0] == 'client') {
            Long stopAfter = null
            if (args.length == 5) {
                if (!(args[4] ==~ /[0-9]+/)) throw new IllegalArgumentException('Stop limit must be positive')
                stopAfter = Long.parseLong(args[4])
                if (stopAfter <= 0) throw new IllegalArgumentException('Stop limit must be positive')
            }
            return client(args[1], port(args[2]), Paths.get(args[3]), stopAfter)
        }
        throw new IllegalArgumentException('Use --help for arguments')
    }
}

try {
    System.exit(FileTransfer.main(args))
} catch (Exception error) {
    System.err.println('Error: ' + error.message)
    System.exit(2)
}
