// Port of the Mac's src/services/emailService.js + signature.js + templateService.js
// Same subject rule (Re: original), same Message-ID / In-Reply-To / References chain,
// same signature handling, inline CID images ({{INLINE_MEME}}, /uploads, /memes) and attachments.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:enough_mail/enough_mail.dart';
import 'prefs.dart';
import 'supa.dart';

const String kSigMarker = '<!--oa:sig-->';
const String kDefaultSignature =
    '<br><br>--<br> <div style="color: #000000 !important; font-family: Arial, sans-serif; font-size: 14px; line-height: 1.5;"> Kind regards,<br> <b>Jubayer Ahamed Jisan</b><br> Video Editor &amp; Content Strategist<br> <b>Portfolio:</b> editorjisan. com </div>';
const String _sigStyle = 'color: #000000 !important; font-family: Arial, sans-serif; font-size: 14px; line-height: 1.5;';
final Random _rnd = Random.secure();

// ----------------------------------------------------------------------------- templates
String resolveSpintax(String text) {
  final re = RegExp(r'\{([^{}]+)\}');
  var result = text;
  var i = 0;
  while (re.hasMatch(result) && i < 15) {
    result = result.replaceAllMapped(re, (m) {
      final parts = m.group(1)!.split('|');
      return parts[_rnd.nextInt(parts.length)];
    });
    i++;
  }
  return result;
}

final RegExp _nameTitles = RegExp(r"^(mr|mrs|ms|miss|mx|dr|prof|professor|sir|madam|md|mohammad|mohammed|muhammad|engr|eng|rev|coach|chef|capt|captain)\.?$", caseSensitive: false);
final RegExp _notAPerson = RegExp(r"\b(studio|studios|media|production|productions|films?|agency|llc|inc|ltd|co|company|group|team|official|channel|tv|podcast|realty|properties|homes|academy|marketing|digital|creative|shop|store|clinic|hq|info|hello|contact|admin|support|sales)\b", caseSensitive: false);

/// Same as smartFirstName() on the Mac: "Dr. sarah-jane LEE" → "Sarah-Jane"; company / handle / empty → "".
String smartFirstName(String raw) {
  var s = raw.replaceAll(RegExp(r'[\u{1F000}-\u{1FFFF}\u{2600}-\u{27BF}]', unicode: true), ' ').replaceAll(RegExp(r'[“”"()\[\]_|]'), ' ').trim();
  if (s.isEmpty || s.contains('@') || RegExp(r'^https?:', caseSensitive: false).hasMatch(s) || _notAPerson.hasMatch(s)) return '';
  final parts = s
      .split(RegExp(r'[\s,]+'))
      .map((p) => p.replaceAll(RegExp(r"^[^\p{L}]+|[^\p{L}'’-]+$", unicode: true), ''))
      .where((p) => p.isNotEmpty)
      .toList();
  while (parts.length > 1 && (_nameTitles.hasMatch(parts.first) || RegExp(r'^\p{L}$', unicode: true).hasMatch(parts.first))) {
    parts.removeAt(0);
  }
  final first = parts.isEmpty ? '' : parts.first;
  if (first.length < 2 || !RegExp(r"^\p{L}[\p{L}'’-]*$", unicode: true).hasMatch(first)) return '';
  String fix(String w) => w.splitMapJoin(RegExp(r"[-'’]"),
      onMatch: (m) => m.group(0)!, onNonMatch: (x) => x.isEmpty ? x : x[0].toUpperCase() + x.substring(1).toLowerCase());
  return (first == first.toLowerCase() || first == first.toUpperCase()) ? fix(first) : first;
}

String parsePlaceholders(String html, {String clientName = '', String company = '', String portfolio = 'editorjisan. com', bool spintax = true}) {
  if (html.isEmpty) return '';
  final full = clientName.trim();
  final parts = full.isEmpty ? <String>[] : full.split(RegExp(r'\s+'));
  final smart = smartFirstName(full);
  final first = smart.isNotEmpty ? smart : 'there';
  final last = parts.length > 1 ? parts.sublist(1).join(' ') : '';
  final comp = company.trim();
  final nameOr = full.isNotEmpty ? full : first;
  var r = html;
  void rep(String pattern, String value, {bool ci = true}) => r = r.replaceAll(RegExp(pattern, caseSensitive: !ci), value);
  rep(r'\{\{\s*client_name\s*\}\}', nameOr);
  rep(r'\{\{\s*prospect_name\s*\}\}', nameOr);
  rep(r'\{\{\s*full_name\s*\}\}', nameOr);
  rep(r'\{\{\s*FullName\s*\}\}', nameOr, ci: false);
  rep(r'\{\{\s*first_name\s*\}\}', first);
  rep(r'\{\{\s*FirstName\s*\}\}', first, ci: false);
  rep(r'\{\{\s*last_name\s*\}\}', last);
  rep(r'\{\{\s*LastName\s*\}\}', last, ci: false);
  rep(r'\{\{\s*name\s*\}\}', nameOr);
  rep(r'\{\{\s*company\s*\}\}', comp.isEmpty ? 'your channel' : comp);
  rep(r'\{\{\s*channel\s*\}\}', comp.isEmpty ? 'your channel' : comp);
  rep(r'\{\{\s*sample_url\s*\}\}', '');
  rep(r'\{\{\s*video_sample_url\s*\}\}', '');
  rep(r'\{\{\s*portfolio\s*\}\}', portfolio);
  if (spintax) {
    r = r.replaceAll(RegExp(r'\{\{\s*INLINE_MEME\s*\}\}'), '@@INLINE_MEME@@');
    r = resolveSpintax(r);
    r = r.replaceAll('@@INLINE_MEME@@', '{{INLINE_MEME}}');
  }
  return r;
}

// ----------------------------------------------------------------------------- signature
String sigToLines(String html) {
  var h = html;
  h = h.replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '');
  h = h.replaceAll(RegExp(r'</(p|div|li|h[1-6])\s*>', caseSensitive: false), '<br>');
  h = h.replaceAll(RegExp(r'<(p|div|li|h[1-6])\b[^>]*>', caseSensitive: false), '');
  h = h.replaceAll('&nbsp;', ' ');
  h = h.replaceAll(RegExp(r'(<br\s*/?>\s*)+', caseSensitive: false), '<br>');
  h = h.replaceAll(RegExp(r'<br>\s+', caseSensitive: false), '<br>').replaceAll(RegExp(r'\s+<br>', caseSensitive: false), '<br>');
  h = h.replaceAll(RegExp(r'^(\s*<br>\s*)+', caseSensitive: false), '').replaceAll(RegExp(r'(\s*<br>\s*)+$', caseSensitive: false), '');
  return h.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
}

String signatureLines(Map<String, dynamic> settings) {
  final custom = (settings['customSignature'] ?? '').toString().trim();
  return sigToLines(custom.isNotEmpty ? custom : kDefaultSignature);
}

String signatureBlock(Map<String, dynamic> settings) => '<div class="oa-sig">${signatureLines(settings)}</div>';
bool sigHandled(String html) => html.contains(kSigMarker) || RegExp('class=["\']oa-sig["\']').hasMatch(html);
String withMarker(String html) => html.contains(kSigMarker) ? html : html + kSigMarker;
String stripMarker(String html) => html.replaceAll(kSigMarker, '');

String sanitizeHtml(String raw) {
  var c = raw;
  c = c.replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '');
  c = c.replaceAll(RegExp('\\son[a-z]+\\s*=\\s*("[^"]*"|\'[^\']*\')', caseSensitive: false), '');
  c = c.replaceAll(RegExp('\\s(contenteditable|data-[a-z-]+)\\s*=\\s*("[^"]*"|\'[^\']*\')', caseSensitive: false), '');
  c = c.replaceAll(RegExp('<img[^>]*(?:\\b(?:width|height)=["\']?1(?:px)?["\']?(?=[\\s>/])|display:\\s*none)[^>]*>', caseSensitive: false), '');
  c = c.replaceAllMapped(RegExp('<a\\s+([^>]*href=["\']([^"\']+)["\'][^>]*)>', caseSensitive: false),
      (m) => '<a href="${m.group(2)}" target="_blank" rel="noopener noreferrer" style="color: #1155cc; text-decoration: underline;">');
  c = c.replaceAll(RegExp(r'<p>', caseSensitive: false), '<p style="margin: 0 0 14px 0; line-height: 1.55;">');
  return c.trim();
}

String appendSignature(String body, Map<String, dynamic> settings) {
  final handled = sigHandled(body);
  final b = stripMarker(body).replaceAll(RegExp('<div[^>]*class=["\']oa-sig["\'][^>]*>', caseSensitive: false), '<div style="$_sigStyle">');
  final clean = sanitizeHtml(b);
  if (handled) return clean;
  final lines = signatureLines(settings);
  String flat(String s) => s.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll('&amp;', '&').replaceAll(RegExp(r'\s+'), ' ');
  var probe = flat(lines).replaceFirst(RegExp(r'^\s*-+\s*'), '').trim();
  if (probe.length > 28) probe = probe.substring(0, 28);
  if (probe.length > 8 && flat(clean).contains(probe)) return clean;
  return '$clean<br><br><div style="$_sigStyle">$lines</div>';
}

String htmlToText(String html) {
  return html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
      .replaceAll(RegExp(r'</div>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<li>', caseSensitive: false), '• ')
      .replaceAll(RegExp(r'</li>', caseSensitive: false), '\n')
      .replaceAllMapped(RegExp('<a[^>]+href=["\']([^"\']+)["\'][^>]*>(.*?)</a>', caseSensitive: false), (m) => '${m.group(2)} (${m.group(1)})')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

String ensureRe(String subject) {
  final t = subject.trim();
  if (RegExp(r'^re:\s*', caseSensitive: false).hasMatch(t)) return t.replaceFirst(RegExp(r'^re:\s*', caseSensitive: false), 'Re: ');
  return 'Re: $t';
}

String newMessageId(String domain) {
  final rand = List.generate(10, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  return '<jisan-$ts-$rand@$domain>';
}

List<Map<String, dynamic>> parseList(dynamic raw) {
  try {
    final v = raw is String ? jsonDecode(raw.isEmpty ? '[]' : raw) : raw;
    if (v is List) return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  } catch (_) {}
  return [];
}

MediaType _guess(String name) {
  try {
    return MediaType.guessFromFileName(name);
  } catch (_) {
    return MediaType.fromText('application/octet-stream');
  }
}

class SendResult {
  final String messageId, subject, fromEmail;
  final String? inReplyTo, references;
  final String mode; // smtp | test_mode
  SendResult(this.messageId, this.subject, this.fromEmail, this.inReplyTo, this.references, this.mode);
}

/// Builds and sends one step (first email or follow-up) exactly like the Mac does.
Future<SendResult> sendStep({
  required Map<String, dynamic> campaign,
  required Map<String, dynamic> step,
  required Map<String, dynamic> settings,
  required AppConfig cfg,
  required Supa supa,
}) async {
  final account = cfg.resolve((campaign['sender_account'] ?? '').toString());
  if (account == null && !cfg.testMode) throw Exception('No App Password saved on this phone for ${campaign['sender_account']}');
  final fromEmail = account?.email ?? (campaign['sender_account'] ?? 'contact@editorjisanhq.com').toString();
  final senderName = (account != null && account.senderName.isNotEmpty)
      ? account.senderName
      : (settings['senderName'] ?? cfg.senderName).toString();
  final stepNo = (step['step_number'] ?? 0) as int;
  final isFollowUp = stepNo > 0;
  final subject = isFollowUp ? ensureRe((campaign['original_subject'] ?? '').toString()) : ((step['subject'] ?? campaign['original_subject']) ?? '').toString().trim();

  final inline = <_Inline>[];
  final attachments = <_Attach>[];
  var html = (step['body_html'] ?? '').toString();
  final campLocal = campaign['local_id'] ?? campaign['id'].toString().substring(0, 8);

  // {{INLINE_MEME}} → CID image of the step's meme
  final memeFile = (step['meme_filename'] ?? '').toString();
  if ((step['include_meme'] ?? 0) == 1 && memeFile.isNotEmpty) {
    final bytes = await supa.download('memes/${memeFile.split('/').last}');
    if (bytes != null) {
      final cid = 'meme_step_${stepNo}_$campLocal@editorjisanhq.com';
      inline.add(_Inline(cid, friendlyImageName(html.split('{{INLINE_MEME}}').first, memeFile.split('/').last), bytes));
      final tag = '<div style="margin: 14px 0;"><img src="cid:$cid" alt="Meme" style="max-width: 460px; width: 100%; height: auto; border-radius: 6px; display: block;" /></div>';
      html = html.contains('{{INLINE_MEME}}') ? html.replaceFirst('{{INLINE_MEME}}', tag) : '$html<br>$tag';
    } else {
      html = html.replaceFirst('{{INLINE_MEME}}', '');
    }
  } else {
    html = html.replaceFirst('{{INLINE_MEME}}', '');
  }

  html = parsePlaceholders(html,
      clientName: (campaign['prospect_name'] ?? '').toString(),
      company: (campaign['prospect_channel'] ?? '').toString(),
      portfolio: (settings['portfolioDomain'] ?? 'editorjisan. com').toString());

  // Every /uploads/... or /memes/... image becomes an inline CID attachment (files come from Supabase Storage)
  final imgRe = RegExp(r'<img\b[^>]*>', caseSensitive: false);
  final out = StringBuffer();
  var last = 0;
  for (final m in imgRe.allMatches(html)) {
    out.write(html.substring(last, m.start));
    last = m.end;
    final tag = m.group(0)!;
    final src = RegExp('src=["\']/(uploads|memes)/([^"\']+)["\']', caseSensitive: false).firstMatch(tag);
    if (src == null) {
      out.write(tag);
      continue;
    }
    final dir = src.group(1)!.toLowerCase();
    final name = Uri.decodeComponent(src.group(2)!).split('/').last;
    var bytes = await supa.download('$dir/$name');
    bytes ??= await supa.download('${dir == 'uploads' ? 'memes' : 'uploads'}/$name');
    if (bytes == null) continue; // same as the Mac: a missing file is dropped, never a broken image
    final cid = 'inline_${name.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}@editorjisanhq.com';
    if (!inline.any((i) => i.cid == cid)) inline.add(_Inline(cid, dir == 'memes' ? friendlyImageName(out.toString(), name) : name, bytes));
    final w = RegExp('width\\s*[:=]\\s*["\']?(\\d{2,4})(?:px)?', caseSensitive: false).firstMatch(tag);
    final widthCss = w != null ? 'width: ${w.group(1)}px; ' : '';
    out.write('<img src="cid:$cid" alt="" style="${widthCss}max-width: 100%; height: auto; display: block; margin: 8px 0;" />');
  }
  out.write(html.substring(last));
  html = out.toString();

  for (final f in parseList(step['attachments_json'])) {
    final stored = (f['filename'] ?? '').toString().split('/').last;
    if (stored.isEmpty) continue;
    final bytes = await supa.download('uploads/$stored') ?? await supa.download('memes/$stored');
    if (bytes != null) attachments.add(_Attach((f['name'] ?? stored).toString(), bytes));
  }

  // Follow-ups never carry the signature (only the first email does) — also cleans older planned steps
  if (isFollowUp) {
    html = stripMarker(html)
            .replaceAll(RegExp(r'''(<div><br\s*/?></div>|<br\s*/?>)*\s*<div[^>]*class=["']oa-sig["'][^>]*>[\s\S]*?</div>''', caseSensitive: false), '')
            .replaceFirst(RegExp(r'(<div><br\s*/?></div>|<br\s*/?>|\s)+$', caseSensitive: false), '') +
        kSigMarker;
  }
  final finalHtml = appendSignature(html, settings);
  final finalText = htmlToText(finalHtml);

  // Thread headers — identical to the Mac
  final domain = fromEmail.contains('@') ? fromEmail.split('@').last : 'editorjisanhq.com';
  final messageId = newMessageId(domain);
  List<String> chain = [];
  try {
    chain = List<String>.from(jsonDecode((campaign['references_chain'] ?? '[]').toString()));
  } catch (_) {}
  final initial = (campaign['initial_message_id'] ?? '').toString();
  if (initial.isNotEmpty && !chain.contains(initial)) chain.insert(0, initial);
  String? inReplyTo;
  String? references;
  if (isFollowUp && chain.isNotEmpty) {
    inReplyTo = initial.isNotEmpty ? initial : chain.last;
    references = chain.join(' ');
  }

  final b = MessageBuilder()
    ..from = [MailAddress(senderName, fromEmail)]
    ..to = [MailAddress((campaign['prospect_name'] ?? '').toString(), (campaign['prospect_email'] ?? '').toString())]
    ..subject = subject
    ..messageId = messageId;
  b.setContentType(MediaSubtype.multipartMixed.mediaType);
  final related = b.addPart(mediaSubtype: MediaSubtype.multipartRelated);
  related.addMultipartAlternative(plainText: finalText, htmlText: finalHtml);
  for (final i in inline) {
    final p = related.addBinary(i.bytes, _guess(i.name),
        filename: i.name, disposition: ContentDispositionHeader.from(ContentDisposition.inline, filename: i.name, size: i.bytes.length));
    p.setHeader('Content-ID', '<${i.cid}>');
  }
  for (final a in attachments) {
    b.addBinary(a.bytes, _guess(a.name), filename: a.name);
  }
  b.setHeader('X-Mailer', 'EditorJisan-Direct-MIME');
  if (inReplyTo != null) b.setHeader('In-Reply-To', inReplyTo);
  if (references != null) b.setHeader('References', references);
  final mime = b.buildMimeMessage();

  if (cfg.testMode) {
    return SendResult(messageId, subject, fromEmail, inReplyTo, references, 'test_mode');
  }

  final smtpHost = account!.effectiveSmtpHost;
  final smtpPort = account.effectiveSmtpPort;
  final smtpUser = account.effectiveSmtpUser;
  final transientNetRe = RegExp(
    r'connection (lost|abort|closed|reset)|errno\s*=\s*103|socketexception|timeoutexception|timed? ?out|handshake|broken pipe|network is unreachable|failed host lookup',
    caseSensitive: false,
  );
  const maxSmtpTries = 3;
  for (var attempt = 1; attempt <= maxSmtpTries; attempt++) {
    final client = SmtpClient('editorjisan-android', isLogEnabled: false);
    try {
      await client.connectToServer(smtpHost, smtpPort, isSecure: account.smtpSecure, timeout: const Duration(seconds: 30));
      await client.ehlo().timeout(const Duration(seconds: 30));
      await client.authenticate(smtpUser, account.pass, AuthMechanism.login).timeout(const Duration(seconds: 30));
      final res = await client.sendMessage(mime).timeout(const Duration(seconds: 120));
      if (!res.isOkStatus) throw Exception('SMTP refused: ${res.message}');
      break;
    } catch (e) {
      if (attempt < maxSmtpTries && transientNetRe.hasMatch(e.toString())) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
        continue;
      }
      rethrow;
    } finally {
      try {
        await client.quit().timeout(const Duration(seconds: 8));
      } catch (_) {
        try {
          await client.disconnect();
        } catch (_) {}
      }
    }
  }
  return SendResult(messageId, subject, fromEmail, inReplyTo, references, 'smtp');
}

/// Same as friendlyImageName() on the Mac: names a meme picture after the line written above it.
String friendlyImageName(String htmlBefore, String original) {
  final e = RegExp(r'\.(jpe?g|png|gif|webp)$', caseSensitive: false).firstMatch(original);
  final ext = (e?.group(0) ?? '.jpg').toLowerCase();
  final lines = htmlBefore
      .replaceAll(RegExp(r'<br\s*/?>|</(div|p)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll(RegExp(r'&nbsp;|&amp;'), ' ')
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  var line = lines.isEmpty ? '' : lines.last;
  if (RegExp(r'^(hi|hey|hello)\b', caseSensitive: false).hasMatch(line) && line.split(RegExp(r'\s+')).length <= 4) line = '';
  final bad = RegExp(r'^(free|win|winner|offer|deal|cash|click|urgent|discount|bonus|guarantee)$');
  final words = line
      .toLowerCase()
      .replaceAll(RegExp(r'\b(haha+|lol|hehe)\b'), ' ')
      .replaceAll(RegExp(r"[’']"), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && !bad.hasMatch(w))
      .take(9)
      .toList();
  final dangling = RegExp(r'^(a|an|the|and|to|of|for|in|on|at|like|with|my|your|is|was|be|just|i|that|this|it|or|but|so|ill|its|if|actually|totally|when|after|before|than|vs|are|were|right)$');
  while (words.length > 2 && dangling.hasMatch(words.last)) {
    words.removeLast();
  }
  return (words.length >= 2 ? words.join('-') : 'a-little-smile-for-you') + ext;
}

class _Inline {
  final String cid, name;
  final Uint8List bytes;
  _Inline(this.cid, this.name, this.bytes);
}

class _Attach {
  final String name;
  final Uint8List bytes;
  _Attach(this.name, this.bytes);
}
