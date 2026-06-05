import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:uuid/uuid.dart';

class HubIdentity {
  final String token;
  final String fingerprint;
  final String alias;
  const HubIdentity(this.token, this.fingerprint, this.alias);

  /// Short disambiguating tag derived from the fingerprint (e.g. "1a2b").
  String get tag => fingerprint.replaceAll('-', '').padRight(4, '0').substring(0, 4);
}

const _adjectives = [
  'Brave', 'Crimson', 'Silent', 'Lucky', 'Cosmic', 'Rapid', 'Golden', 'Misty',
  'Clever', 'Bold', 'Lunar', 'Solar', 'Jade', 'Amber', 'Swift', 'Quiet',
];
const _nouns = [
  'Falcon', 'Otter', 'Tiger', 'Comet', 'Maple', 'Raven', 'Lynx', 'Heron',
  'Fox', 'Bison', 'Koi', 'Wolf', 'Crane', 'Ibex', 'Orca', 'Hawk',
];

String _generateAlias() {
  final r = Random();
  return '${_adjectives[r.nextInt(_adjectives.length)]} ${_nouns[r.nextInt(_nouns.length)]}';
}

File _identityFile() {
  final home = Platform.environment['USERPROFILE'] ??
      Platform.environment['HOME'] ??
      Directory.current.path;
  final sep = Platform.pathSeparator;
  return File('$home$sep.cln${sep}hub.json');
}

/// Load a stable {token, fingerprint, alias} from `<home>/.cln/hub.json`,
/// creating/filling missing fields on first run. Persistence keeps the Hub
/// identity (dedup), token, and friendly device name stable across restarts.
HubIdentity loadOrCreateIdentity() {
  final file = _identityFile();
  String? token, fingerprint, alias;
  try {
    if (file.existsSync()) {
      final m = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      token = m['token']?.toString();
      fingerprint = m['fingerprint']?.toString();
      alias = m['alias']?.toString();
    }
  } catch (_) {/* regenerate below */}

  const uuid = Uuid();
  final id = HubIdentity(
    (token != null && token.isNotEmpty) ? token : uuid.v4().replaceAll('-', ''),
    (fingerprint != null && fingerprint.isNotEmpty) ? fingerprint : uuid.v4(),
    (alias != null && alias.isNotEmpty) ? alias : _generateAlias(),
  );
  _write(file, id);
  return id;
}

/// Persist a renamed alias (keeping the existing token + fingerprint).
HubIdentity saveAlias(String alias) {
  final current = loadOrCreateIdentity();
  final next = HubIdentity(current.token, current.fingerprint, alias.trim().isEmpty ? current.alias : alias.trim());
  _write(_identityFile(), next);
  return next;
}

void _write(File file, HubIdentity id) {
  try {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode({
      'token': id.token,
      'fingerprint': id.fingerprint,
      'alias': id.alias,
    }));
  } catch (_) {/* non-fatal */}
}
