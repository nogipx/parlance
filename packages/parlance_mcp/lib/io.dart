/// Native host ingress, local MCP over HTTP and standalone transports.
library;

export 'src/socket_server.dart';
export 'src/collector.dart' show Collector;
export 'src/collector_lan.dart' show CollectorLan;
export 'src/local_collector.dart' show LocalCollector;
export 'src/mcp_access.dart' show localMcpToken;
export 'src/http_server.dart' show defaultMcpPort;
export 'src/http_client.dart' show McpHttpClient;
