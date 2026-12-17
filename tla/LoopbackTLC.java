// Runs TLC with every RMI server socket bound to 127.0.0.1.
//
// TLC's fingerprint set (tlc2.tool.fp.FPSet) extends UnicastRemoteObject, a
// leftover of distributed TLC, so constructing it exports an RMI endpoint on
// an anonymous port on EVERY interface (lsof: *:54142, 2026-12-15). No JVM
// flag changes the bind address: java.rmi.server.hostname only changes the
// address RMI advertises. Installing a socket factory before TLC starts does.
//
// Usage (single-file source launch, Java 11+; nothing to build):
//   java -cp tla2tools.jar tla/LoopbackTLC.java <TLC arguments>
import java.io.IOException;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.rmi.server.RMISocketFactory;

public class LoopbackTLC {
    public static void main(String[] args) throws Exception {
        final InetAddress loopback = InetAddress.getLoopbackAddress();
        RMISocketFactory.setSocketFactory(new RMISocketFactory() {
            @Override public ServerSocket createServerSocket(int port) throws IOException {
                return new ServerSocket(port, 50, loopback);
            }
            @Override public Socket createSocket(String host, int port) throws IOException {
                return new Socket(loopback, port);
            }
        });
        tlc2.TLC.main(args);
    }
}
