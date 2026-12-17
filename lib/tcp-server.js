export const startTcpEchoServer = (port = 19999, hostname = "127.0.0.1") => {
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
