const DEFAULT_PORT = 19999,
  DEFAULT_HOST = "127.0.0.1";

export const startTcpEchoServer = (port = DEFAULT_PORT, hostname = DEFAULT_HOST) => {
  const decoder = new TextDecoder();
  return Bun.listen({
    hostname,
    port,
    socket: {
      data(socket, data) {
        socket.write("echo:" + decoder.decode(data));
        socket.end();
      },
    },
  });
};
