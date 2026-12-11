import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// One sender mailbox (Gmail / Google Workspace / Zoho / custom SMTP) with its App Password.
class SenderAccount {
  final String email;
  final String pass;
  final String smtpHost;
  final int smtpPort;
  final bool smtpSecure;
  final String smtpUser;
  final String imapHost;
  final String senderName;

  const SenderAccount(
    this.email,
    this.pass, {
    this.smtpHost = 'smtp.gmail.com',
    this.smtpPort = 465,
    this.smtpSecure = true,
    this.smtpUser = '',
    this.imapHost = '',
    this.senderName = '',
  });

  String get effectiveSmtpHost => smtpHost.trim().isNotEmpty ? smtpHost.trim() : 'smtp.gmail.com';
  int get effectiveSmtpPort => smtpPort > 0 ? smtpPort : 465;
  String get effectiveSmtpUser => smtpUser.trim().isNotEmpty ? smtpUser.trim() : email;
  String get effectiveImapHost {
    if (imapHost.trim().isNotEmpty) return imapHost.trim();
    if (effectiveSmtpHost.toLowerCase().contains('zoho')) return 'imappro.zoho.com';
    return 'imap.gmail.com';
  }

  Map<String, dynamic> toJson() => {
        'email': email,
        'pass': pass,
        'smtpHost': effectiveSmtpHost,
        'smtpPort': effectiveSmtpPort,
        'smtpSecure': smtpSecure,
        'smtpUser': smtpUser,
        'imapHost': imapHost,
        'senderName': senderName,
      };

  static SenderAccount fromJson(Map<String, dynamic> j) => SenderAccount(
        (j['email'] ?? '').toString().trim().toLowerCase(),
        (j['pass'] ?? '').toString().replaceAll(RegExp(r'\s+'), ''),
        smtpHost: (j['smtpHost'] ?? 'smtp.gmail.com').toString().trim(),
        smtpPort: int.tryParse((j['smtpPort'] ?? '465').toString()) ?? 465,
        smtpSecure: j['smtpSecure'] != false,
        smtpUser: (j['smtpUser'] ?? '').toString().trim().toLowerCase(),
        imapHost: (j['imapHost'] ?? '').toString().trim(),
        senderName: (j['senderName'] ?? '').toString().trim(),
      );
}

/// Everything the phone keeps for itself (never uploaded): cloud link + App Passwords.
class AppConfig {
  String url;
  String key;
  String senderName;
  String defaultSender;
  List<SenderAccount> accounts;
  bool testMode; // true = build every email but never really send it
  bool notifyOnSend; // true = notify phone whenever Mac or Phone sends an email

  AppConfig({
    this.url = '',
    this.key = '',
    this.senderName = 'Editor Jisan',
    this.defaultSender = '',
    this.accounts = const [],
    this.testMode = false,
    this.notifyOnSend = true,
  });

  bool get cloudReady => url.startsWith('http') && key.isNotEmpty;
  bool get canSend => accounts.any((a) => a.pass.isNotEmpty);

  SenderAccount? accountFor(String email) {
    final e = email.trim().toLowerCase();
    for (final a in accounts) {
      if (a.email == e && a.pass.isNotEmpty) return a;
    }
    return null;
  }

  /// The account a campaign is sent from (falls back to the first account that has a password).
  SenderAccount? resolve(String wanted) {
    return accountFor(wanted) ?? accountFor(defaultSender) ?? (accounts.where((a) => a.pass.isNotEmpty).isNotEmpty ? accounts.firstWhere((a) => a.pass.isNotEmpty) : null);
  }

  static Future<AppConfig> load() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    List<SenderAccount> accounts = [];
    try {
      final raw = jsonDecode(p.getString('oa_accounts') ?? '[]') as List;
      accounts = raw.map((e) => SenderAccount.fromJson(Map<String, dynamic>.from(e))).where((a) => a.email.isNotEmpty).toList();
    } catch (_) {}
    return AppConfig(
      url: p.getString('oa_url') ?? '',
      key: p.getString('oa_key') ?? '',
      senderName: p.getString('oa_sender_name') ?? 'Editor Jisan',
      defaultSender: p.getString('oa_default_sender') ?? (accounts.isNotEmpty ? accounts.first.email : ''),
      accounts: accounts,
      testMode: p.getBool('oa_test_mode') ?? false,
      notifyOnSend: p.getBool('oa_notify_on_send') ?? true,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('oa_url', url.trim().replaceAll(RegExp(r'/+$'), ''));
    await p.setString('oa_key', key.trim());
    await p.setString('oa_sender_name', senderName);
    await p.setString('oa_default_sender', defaultSender.trim().toLowerCase());
    await p.setString('oa_accounts', jsonEncode(accounts.map((a) => a.toJson()).toList()));
    await p.setBool('oa_test_mode', testMode);
    await p.setBool('oa_notify_on_send', notifyOnSend);
  }

  /// Applies the "EJOA1:..." code copied from the Mac (Settings → Copy phone code).
  static AppConfig? fromSetupCode(String code, AppConfig current) {
    final c = code.trim();
    if (!c.startsWith('EJOA1:')) return null;
    try {
      final j = jsonDecode(utf8.decode(base64.decode(c.substring(6)))) as Map<String, dynamic>;
      final accounts = ((j['accounts'] ?? []) as List).map((e) => SenderAccount.fromJson(Map<String, dynamic>.from(e))).toList();
      return AppConfig(
        url: (j['url'] ?? current.url).toString(),
        key: (j['key'] ?? current.key).toString(),
        senderName: (j['senderName'] ?? current.senderName).toString(),
        defaultSender: (j['defaultSender'] ?? (accounts.isNotEmpty ? accounts.first.email : '')).toString().toLowerCase(),
        accounts: accounts.isNotEmpty ? accounts : current.accounts,
        testMode: current.testMode,
        notifyOnSend: current.notifyOnSend,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Small key/value state shared between the UI and the background engine.
class EngineState {
  static Future<SharedPreferences> _p() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    return p;
  }

  static Future<Map<String, dynamic>> read() async {
    final p = await _p();
    try {
      return Map<String, dynamic>.from(jsonDecode(p.getString('oa_engine_state') ?? '{}'));
    } catch (_) {
      return {};
    }
  }

  static Future<void> merge(Map<String, dynamic> patch) async {
    final p = await _p();
    final cur = await read();
    cur.addAll(patch);
    await p.setString('oa_engine_state', jsonEncode(cur));
  }

  static Future<Set<String>> stringSet(String key) async {
    final p = await _p();
    return (p.getStringList(key) ?? const []).toSet();
  }

  static Future<void> addToSet(String key, Iterable<String> values, {int keep = 600}) async {
    final p = await _p();
    final list = (p.getStringList(key) ?? <String>[]);
    for (final v in values) {
      if (!list.contains(v)) list.add(v);
    }
    await p.setStringList(key, list.length > keep ? list.sublist(list.length - keep) : list);
  }

  static Future<String?> cache(String key) async => (await _p()).getString('oa_cache_$key');
  static Future<void> setCache(String key, String value) async => (await _p()).setString('oa_cache_$key', value);
}
