from kaptik.server.flight import FlightServer

if __name__ == '__main__':
    server = FlightServer()
    try:
        server.serve()
    except KeyboardInterrupt:
        print("KeyboardInterrupt: Exiting...")
        server.server_shutdown()
