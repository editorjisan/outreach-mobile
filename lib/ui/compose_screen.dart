import 'package:flutter/cupertino.dart';
import '../core/bg_service.dart';
import '../core/data.dart';
import '../core/planner.dart';
import 'app_model.dart';
import 'widgets.dart';

class ComposeScreen extends StatefulWidget {
  final VoidCallback onScheduled;
  const ComposeScreen({super.key, required this.onScheduled});
  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final to = TextEditingController();
  final name = TextEditingController();
  final company = TextEditingController();
  final subject = TextEditingController();
  final body = TextEditingController();
  Country? country;
  String? sender;
  bool asap = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    Geo.init().then((_) => setState(() => country ??= Geo.byId('US')));
  }

  @override
  Widget build(BuildContext context) {
    final m = ModelScope.of(context);
    final accounts = m.cfg.accounts.where((a) => a.pass.isNotEmpty).map((a) => a.email).toList();
    if (accounts.isEmpty && m.cfg.defaultSender.isNotEmpty) accounts.add(m.cfg.defaultSender);
    sender ??= accounts.contains(m.cfg.defaultSender) ? m.cfg.defaultSender : (accounts.isNotEmpty ? accounts.first : null);

    return CupertinoPageScaffold(
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          const CupertinoSliverNavigationBar(largeTitle: Text('New email')),
          SliverList(
            delegate: SliverChildListDelegate([
              if (!m.cfg.cloudReady)
                CardBox(child: Text('Connect the cloud first: Settings → Paste setup code (copy it on your Mac in Settings → Cloud sync).', style: TextStyle(color: subText(context)))),
              CupertinoFormSection.insetGrouped(
                header: const Text('TO'),
                children: [
                  CupertinoTextFormFieldRow(controller: to, placeholder: 'creator@channel.com', keyboardType: TextInputType.emailAddress, autocorrect: false, prefix: _p('Email')),
                  CupertinoTextFormFieldRow(controller: name, placeholder: 'Marques Brownlee', textCapitalization: TextCapitalization.words, prefix: _p('Name')),
                  CupertinoTextFormFieldRow(controller: company, placeholder: 'Channel / company (optional)', prefix: _p('Channel')),
                  _tapRow(context, 'Country', country == null ? 'Choose' : '${country!.flag}  ${country!.name}', () => _pickCountry(context)),
                  if (accounts.length > 1) _tapRow(context, 'From', sender ?? '', () => _pickSender(context, accounts)),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                header: const Text('EMAIL'),
                footer: const Text('Use {Hi|Hey} for a random greeting and {{first_name}} for their name. Your signature is added automatically.'),
                children: [
                  CupertinoTextFormFieldRow(controller: subject, placeholder: 'Subject', prefix: _p('Subject')),
                  CupertinoTextFormFieldRow(controller: body, placeholder: '{Hi|Hey} {{first_name}},\n\n…', minLines: 8, maxLines: 20, keyboardType: TextInputType.multiline),
                ],
              ),
              CupertinoFormSection.insetGrouped(
                children: [
                  CupertinoFormRow(
                    prefix: const Text('Send as soon as allowed'),
                    helper: Text('Otherwise a random minute inside their 9:00–11:30 morning', style: TextStyle(color: subText(context), fontSize: 12)),
                    child: CupertinoSwitch(value: asap, activeTrackColor: Brand.orange, onChanged: (v) => setState(() => asap = v)),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: CupertinoButton.filled(
                  onPressed: busy ? null : () => _next(context, m),
                  child: busy ? const CupertinoActivityIndicator(color: CupertinoColors.white) : const Text('Next — review follow-ups', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 140),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _p(String t) => SizedBox(width: 70, child: Text(t, style: const TextStyle(fontWeight: FontWeight.w500)));

  Widget _tapRow(BuildContext c, String label, String value, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: CupertinoFormRow(
          prefix: _p(label),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            Flexible(child: Text(value, overflow: TextOverflow.ellipsis, style: TextStyle(color: subText(c)))),
            const SizedBox(width: 6),
            Icon(CupertinoIcons.chevron_right, size: 16, color: subText(c)),
          ]),
        ),
      );

  void _pickSender(BuildContext c, List<String> accounts) {
    showCupertinoModalPopup(
      context: c,
      builder: (ctx) => CupertinoActionSheet(
        title: const Text('Send from'),
        actions: [for (final a in accounts) CupertinoActionSheetAction(onPressed: () { setState(() => sender = a); Navigator.pop(ctx); }, child: Text(a))],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
      ),
    );
  }

  Future<void> _pickCountry(BuildContext c) async {
    await Geo.init();
    if (!c.mounted) return;
    final picked = await Navigator.of(c).push<Country>(CupertinoPageRoute(builder: (_) => const _CountryPicker()));
    if (picked != null) setState(() => country = picked);
  }

  Future<void> _next(BuildContext c, AppModel m) async {
    final email = to.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) return showMessage(c, 'Please enter a valid email address.');
    if (name.text.trim().isEmpty) return showMessage(c, 'Please add the client\'s name.', 'Every email greets them by name, so the name cannot be empty.');
    if (country == null) return showMessage(c, 'Please choose the client\'s country.');
    if (subject.text.trim().isEmpty) return showMessage(c, 'Please add a subject.');
    if (body.text.trim().isEmpty) return showMessage(c, 'Your email is empty.');
    if (sender == null) return showMessage(c, 'No sender account', 'Add an App Password in Settings → Sender accounts.');
    setState(() => busy = true);
    try {
      final plan = await Repo.buildPlan(email: email, name: name.text.trim(), company: company.text.trim(), country: country!, subject: subject.text.trim(), bodyText: body.text, senderAccount: sender!, asap: asap);
      if (!c.mounted) return;
      final ok = await Navigator.of(c).push<bool>(CupertinoPageRoute(builder: (_) => ModelScope(model: m, child: PlanScreen(plan: plan))));
      if (ok == true) {
        to.clear(); name.clear(); company.clear(); subject.clear(); body.clear();
        widget.onScheduled();
      }
    } catch (e) {
      if (c.mounted) showMessage(c, 'Could not plan this email', e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _CountryPicker extends StatefulWidget {
  const _CountryPicker();
  @override
  State<_CountryPicker> createState() => _CountryPickerState();
}

class _CountryPickerState extends State<_CountryPicker> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final list = Geo.countries.where((c) => q.isEmpty || c.name.toLowerCase().contains(q.toLowerCase()) || c.id.toLowerCase() == q.toLowerCase()).toList();
    return CupertinoPageScaffold(
      navigationBar: const CupertinoNavigationBar(middle: Text('Country'), previousPageTitle: 'Back'),
      child: SafeArea(
        child: Column(children: [
          Padding(padding: const EdgeInsets.all(12), child: CupertinoSearchTextField(autofocus: true, onChanged: (v) => setState(() => q = v))),
          Expanded(
            child: ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, __) => Container(height: 0.5, margin: const EdgeInsets.only(left: 56), color: hair(context)),
              itemBuilder: (_, i) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.pop(context, list[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  child: Row(children: [
                    Text(list[i].flag, style: const TextStyle(fontSize: 22)),
                    const SizedBox(width: 14),
                    Expanded(child: Text(list[i].name, style: const TextStyle(fontSize: 16))),
                    Text(list[i].timezone.split('/').last.replaceAll('_', ' '), style: TextStyle(color: subText(context), fontSize: 12.5)),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Step 2: review the first email + one random version of every follow-up, then schedule.
class PlanScreen extends StatefulWidget {
  final Plan plan;
  const PlanScreen({super.key, required this.plan});
  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  bool saving = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.plan;
    final tz = p.country.timezone;
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(middle: const Text('Review'), previousPageTitle: 'Edit'),
      child: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                  child: Text('${p.country.flag}  ${p.name.isEmpty ? p.email : p.name} · ${p.steps.where((s) => !s.skip).length} emails in one thread · from ${p.senderAccount}',
                      style: TextStyle(color: subText(context), fontSize: 13)),
                ),
                for (var i = 0; i < p.steps.length; i++) _card(context, p.steps[i], i, tz),
                const SizedBox(height: 20),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: CupertinoButton.filled(
                onPressed: saving ? null : () => _schedule(context),
                child: saving ? const CupertinoActivityIndicator(color: CupertinoColors.white) : const Text('Schedule', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _card(BuildContext c, PlanStep s, int i, String tz) {
    return Opacity(
      opacity: s.skip ? 0.45 : 1,
      child: CardBox(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(s.stepNumber == 0 ? 'First email' : 'Follow-up ${s.stepNumber}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            if (s.isMeme) const Padding(padding: EdgeInsets.only(left: 6), child: Text('😂')),
            const Spacer(),
            if (s.stepNumber > 0) ...[
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(28, 28),
                onPressed: () => setState(() => Repo.shuffle(widget.plan, i)),
                child: const Icon(CupertinoIcons.shuffle, size: 20, color: Brand.orange),
              ),
              CupertinoSwitch(value: !s.skip, activeTrackColor: Brand.emerald, onChanged: (v) => setState(() => s.skip = !v)),
            ],
          ]),
          const SizedBox(height: 4),
          Text('${fmtMine(s.slot.date)}  ·  their ${fmtLocal(s.slot.date, tz)}${s.gapDays > 0 ? '  ·  +${s.gapDays}d' : ''}', style: TextStyle(color: subText(c), fontSize: 12.5)),
          const SizedBox(height: 10),
          Text(s.subject, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
          const SizedBox(height: 4),
          Text(stripHtml(s.body), style: const TextStyle(fontSize: 14, height: 1.35)),
          if (s.title.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Version: ${s.title}', style: TextStyle(color: subText(c), fontSize: 11.5))),
        ]),
      ),
    );
  }

  Future<void> _schedule(BuildContext c) async {
    setState(() => saving = true);
    try {
      try {
        await Repo.schedule(widget.plan);
      } on DuplicateCampaign {
        if (!c.mounted) return;
        if (!await confirm(c, 'Already in a sequence', 'This person already has an active sequence. Start another one anyway?', ok: 'Start anyway')) return;
        widget.plan.allowDuplicate = true;
        await Repo.schedule(widget.plan);
      }
      BgService.kick();
      if (!c.mounted) return;
      final first = widget.plan.steps.first.slot;
      toast(c, 'Scheduled ✓  First email ${fmtMine(first.date)}');
      ModelScope.of(c).refresh(quiet: true);
      Navigator.pop(c, true);
    } catch (e) {
      if (c.mounted) showMessage(c, 'Could not schedule', e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }
}
