/// cln/1 wire constants shared by the client. Mirrors docs/PROTOCOL.md.
class Cln {
  static const protocol = 'cln/1';
  static const basePath = '/api/cln/v1';
  static const wsPath = '/api/cln/v1/ws';
  static const defaultPort = 53319;
}

class NotifType {
  static const complete = 'complete';
  static const needsInput = 'needs_input';
  static const error = 'error';
  static const custom = 'custom';
}

class SessState {
  static const active = 'active';
  static const waiting = 'waiting';
  static const ended = 'ended';
}
