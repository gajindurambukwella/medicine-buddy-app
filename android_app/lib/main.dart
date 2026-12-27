import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart' as mobile_scanner;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_strings.dart';
import 'cloud_alarm_service.dart';
import 'family_push_service.dart';

const _ink = Color(0xFF153449);
const _green = Color(0xFF146B50);
const _mint = Color(0xFFE1F2E8);
const _canvas = Color(0xFFF2F6F5);
const _muted = Color(0xFF607583);
const _line = Color(0xFFDDE7E4);
const _danger = Color(0xFFAD4B35);
const _systemSettingsChannel = MethodChannel(
  'org.medicinebuddy/system_settings',
);
final ValueNotifier<String> _appLanguage = ValueNotifier<String>('en');
final ValueNotifier<bool> _passwordRecoveryPending = ValueNotifier<bool>(false);
const _authRedirect = 'org.medicinebuddy.app://auth-callback';
const _supabaseUrl = 'https://rvyyafgpagkpnyundfsi.supabase.co';
const _supabasePublishableKey =
    'sb_publishable_gZydx2wy-K8OUb-7mJTr5w_A8SMbmWR';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: _supabaseUrl,
    publishableKey: _supabasePublishableKey,
  );
  _db.auth.onAuthStateChange.listen((state) {
    if (state.event == AuthChangeEvent.passwordRecovery) {
      _passwordRecoveryPending.value = true;
    } else if (state.event == AuthChangeEvent.signedOut) {
      _passwordRecoveryPending.value = false;
    }
  });
  final alarms = CloudAlarmService();
  await alarms.initialize();
  runApp(MedicineBuddyApp(alarms: alarms));
}

SupabaseClient get _db => Supabase.instance.client;

class MedicineBuddyApp extends StatefulWidget {
  const MedicineBuddyApp({super.key, required this.alarms});
  final CloudAlarmService alarms;

  @override
  State<MedicineBuddyApp> createState() => _MedicineBuddyAppState();
}

class _MedicineBuddyAppState extends State<MedicineBuddyApp> {
  String _language = 'en';
  String? _role;
  bool _startupReady = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStartupState());
  }

  Future<void> _loadStartupState() async {
    final minimumSplashTime = Future<void>.delayed(const Duration(seconds: 1));
    final preferences = await SharedPreferences.getInstance();
    final saved = preferences.getString('medicine_buddy_language') ?? 'en';
    var role = preferences.getString('medicine_buddy_role');
    if (role != 'family' && role != 'elder') role = null;

    // Preserve a role for people upgrading from a build that did not yet save it.
    if (role == null) {
      final user = _db.auth.currentUser;
      if (user?.email != null) {
        role = 'family';
      } else if (user != null ||
          preferences.getString('medicine_buddy_last_elder_id') != null) {
        role = 'elder';
      }
      if (role != null) {
        await preferences.setString('medicine_buddy_role', role);
      }
    }

    final language = appStrings.containsKey(saved) ? saved : 'en';
    _appLanguage.value = language;
    await minimumSplashTime;
    if (!mounted) return;
    setState(() {
      _language = language;
      _role = role;
      _startupReady = true;
    });
  }

  Future<void> _selectRole(String role) async {
    if (role != 'family' && role != 'elder') return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('medicine_buddy_role', role);
    if (mounted) setState(() => _role = role);
  }

  Future<void> _setLanguage(String language) async {
    if (!appStrings.containsKey(language)) return;
    _appLanguage.value = language;
    setState(() => _language = language);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('medicine_buddy_language', language);
  }

  Widget _home(String language) {
    if (!_startupReady) {
      return const _AppLoadingScreen();
    }
    if (_role == null) {
      return WelcomeScreen(
        language: language,
        onLanguageChanged: _setLanguage,
        onRoleSelected: _selectRole,
      );
    }
    if (_role == 'elder') {
      return ElderEntryScreen(language: language, alarms: widget.alarms);
    }
    return FamilySessionGate(language: language, alarms: widget.alarms);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: _green, surface: _canvas);
    return ValueListenableBuilder<String>(
      valueListenable: _appLanguage,
      builder: (context, language, _) => MaterialApp(
        title: 'Medicine Buddy',
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('si'), Locale('ta')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          scaffoldBackgroundColor: _canvas,
          appBarTheme: const AppBarTheme(
            backgroundColor: _ink,
            foregroundColor: Colors.white,
            elevation: 0,
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: _line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: _green, width: 1.5),
            ),
          ),
          cardTheme: CardThemeData(
            color: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(color: _line),
            ),
          ),
        ),
        home: _home(language),
      ),
    );
  }
}

class _AppLoadingScreen extends StatelessWidget {
  const _AppLoadingScreen();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 142,
              height: 142,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: _green, width: 5),
              ),
              alignment: Alignment.center,
              child: const BuddyLogo(size: 86),
            ),
            const SizedBox(height: 22),
            const Text(
              'Medicine Buddy',
              style: TextStyle(
                color: _ink,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({
    super.key,
    required this.language,
    required this.onLanguageChanged,
    required this.onRoleSelected,
  });
  final String language;
  final ValueChanged<String> onLanguageChanged;
  final Future<void> Function(String role) onRoleSelected;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: LanguageMenu(
                    language: language,
                    onChanged: onLanguageChanged,
                  ),
                ),
                const SizedBox(height: 34),
                const Center(child: BuddyLogo(size: 94)),
                const SizedBox(height: 20),
                Text(
                  tr(language, 'welcome'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 29,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  tr(language, 'app_subtitle'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, color: _muted),
                ),
                const SizedBox(height: 36),
                Text(
                  tr(language, 'choose_role'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 16),
                _RoleCard(
                  icon: Icons.family_restroom_rounded,
                  title: tr(language, 'family_role'),
                  subtitle: tr(language, 'manage'),
                  onTap: () => unawaited(onRoleSelected('family')),
                ),
                const SizedBox(height: 12),
                _RoleCard(
                  icon: Icons.accessibility_new_rounded,
                  title: tr(language, 'elder_role'),
                  subtitle: tr(language, 'pair_setup'),
                  onTap: () => unawaited(onRoleSelected('elder')),
                ),
                const SizedBox(height: 24),
                SafetyNote(language: language),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(19),
          child: Row(
            children: [
              CircleAvatar(
                radius: 25,
                backgroundColor: _mint,
                child: Icon(icon, color: _green, size: 27),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 14, color: _muted),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 17,
                color: _green,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class FamilySessionGate extends StatelessWidget {
  const FamilySessionGate({
    super.key,
    required this.language,
    required this.alarms,
  });

  final String language;
  final CloudAlarmService alarms;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _passwordRecoveryPending,
      builder: (context, recovering, _) {
        if (recovering) return ChangePasswordScreen(language: language);
        return StreamBuilder<dynamic>(
          stream: _db.auth.onAuthStateChange,
          builder: (context, _) {
            if (_db.auth.currentUser?.email != null) {
              return FamilyHomeScreen(language: language, alarms: alarms);
            }
            return FamilyAuthScreen(language: language, alarms: alarms);
          },
        );
      },
    );
  }
}

class FamilyAuthScreen extends StatefulWidget {
  const FamilyAuthScreen({
    super.key,
    required this.language,
    required this.alarms,
  });
  final String language;
  final CloudAlarmService alarms;

  @override
  State<FamilyAuthScreen> createState() => _FamilyAuthScreenState();
}

class _FamilyAuthScreenState extends State<FamilyAuthScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false;
  bool _busy = false;
  bool _showPassword = false;
  String? _notice;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      if (_creating) {
        final response = await _db.auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
        );
        if (!mounted) return;
        if (response.session == null) {
          setState(() {
            _creating = false;
            _notice = tr(widget.language, 'check_email');
          });
          return;
        }
      } else {
        await _db.auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } catch (error) {
      if (mounted)
        setState(() => _error = _friendlyError(error, widget.language));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _googleSignIn() async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final launched = await _db.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: _authRedirect,
      );
      if (!launched) throw StateError(tr(widget.language, 'google_failed'));
    } catch (error) {
      if (mounted)
        setState(() => _error = _friendlyError(error, widget.language));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = tr(widget.language, 'valid_email'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _db.auth.resetPasswordForEmail(email, redirectTo: _authRedirect);
      if (mounted) setState(() => _notice = tr(widget.language, 'reset_sent'));
    } catch (error) {
      if (mounted)
        setState(() => _error = _friendlyError(error, widget.language));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.language, 'family_signin'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              const Center(child: BuddyLogo(size: 76)),
              const SizedBox(height: 22),
              Text(
                tr(
                  widget.language,
                  _creating ? 'create_account' : 'family_signin',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 22),
              Form(
                key: _form,
                child: Column(
                  children: [
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: tr(widget.language, 'email'),
                        prefixIcon: const Icon(Icons.mail_outline),
                      ),
                      validator: (value) =>
                          value == null || !value.contains('@')
                          ? tr(widget.language, 'valid_email')
                          : null,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _password,
                      onFieldSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: tr(widget.language, 'password'),
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: tr(
                            widget.language,
                            _showPassword ? 'hide_password' : 'show_password',
                          ),
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                          icon: Icon(
                            _showPassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        ),
                      ),
                      obscureText: !_showPassword,
                      validator: (value) => value == null || value.length < 8
                          ? tr(widget.language, 'password_length')
                          : null,
                    ),
                  ],
                ),
              ),
              if (_notice != null) ...[
                const SizedBox(height: 14),
                _InfoBox(text: _notice!, icon: Icons.mark_email_read_outlined),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                _InfoBox(
                  text: _error!,
                  icon: Icons.error_outline,
                  danger: true,
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _busy ? null : _submit,
                icon: _busy
                    ? const SizedBox(
                        width: 19,
                        height: 19,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.arrow_forward_rounded),
                label: Text(
                  tr(widget.language, _creating ? 'sign_up' : 'sign_in'),
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  backgroundColor: _green,
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (!_creating)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : _forgotPassword,
                    child: Text(tr(widget.language, 'forgot_password')),
                  ),
                ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _googleSignIn,
                icon: Image.asset(
                  'assets/google_logo.png',
                  width: 22,
                  height: 22,
                  excludeFromSemantics: true,
                ),
                label: Text(tr(widget.language, 'google_signin')),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  foregroundColor: _ink,
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _creating = !_creating;
                        _error = null;
                        _notice = null;
                      }),
                child: Text(
                  tr(
                    widget.language,
                    _creating ? 'switch_to_signin' : 'switch_to_signup',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key, required this.language});
  final String language;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  bool _busy = false;
  bool _updated = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _updatePassword() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _db.auth.updateUser(UserAttributes(password: _password.text));
      if (mounted) setState(() => _updated = true);
    } catch (error) {
      if (mounted)
        setState(() => _error = _friendlyError(error, widget.language));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.language, 'reset_password'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(24),
            shrinkWrap: true,
            children: [
              const Center(child: BuddyLogo(size: 76)),
              const SizedBox(height: 22),
              Text(
                tr(
                  widget.language,
                  _updated ? 'password_updated' : 'choose_new_password',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              if (!_updated) ...[
                const SizedBox(height: 22),
                Form(
                  key: _form,
                  child: TextFormField(
                    controller: _password,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'new_password'),
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        tooltip: tr(
                          widget.language,
                          _showPassword ? 'hide_password' : 'show_password',
                        ),
                        onPressed: () =>
                            setState(() => _showPassword = !_showPassword),
                        icon: Icon(
                          _showPassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                    obscureText: !_showPassword,
                    validator: (value) => value == null || value.length < 8
                        ? tr(widget.language, 'password_length')
                        : null,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  _InfoBox(
                    text: _error!,
                    icon: Icons.error_outline,
                    danger: true,
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _updatePassword,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: _green,
                  ),
                  child: _busy
                      ? const CircularProgressIndicator(color: Colors.white)
                      : Text(tr(widget.language, 'update_password')),
                ),
              ] else ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => _passwordRecoveryPending.value = false,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: _green,
                  ),
                  child: Text(tr(widget.language, 'continue')),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class FamilyHomeScreen extends StatefulWidget {
  const FamilyHomeScreen({
    super.key,
    required this.language,
    required this.alarms,
  });
  final String language;
  final CloudAlarmService alarms;

  @override
  State<FamilyHomeScreen> createState() => _FamilyHomeScreenState();
}

class _FamilyHomeScreenState extends State<FamilyHomeScreen> {
  late String _language;
  late final String _familyId;
  late Stream<List<Map<String, dynamic>>> _elders;
  late final Stream<List<Map<String, dynamic>>> _requests;
  late final Stream<List<Map<String, dynamic>>> _events;
  StreamSubscription<List<Map<String, dynamic>>>? _doseSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _requestSubscription;
  StreamSubscription<List<Map<String, dynamic>>>? _membershipSubscription;
  final Set<String> _seen = {};
  final Set<String> _seenRequests = {};
  final Set<String> _seenNoResponse = {};
  bool _firstRequestSnapshot = true;
  bool _firstMembershipSnapshot = true;
  bool _checkingNoResponse = false;
  Timer? _noResponseTimer;

  @override
  void initState() {
    super.initState();
    _language = widget.language;
    _familyId = _db.auth.currentUser!.id;
    _elders = _elderProfileStream();
    _requests = _db
        .from('pairing_requests')
        .stream(primaryKey: ['id'])
        .order('created_at', ascending: false);
    _events = _db
        .from('dose_events')
        .stream(primaryKey: ['id'])
        .order('responded_at', ascending: false);
    _membershipSubscription = _db
        .from('family_members')
        .stream(primaryKey: ['id'])
        .eq('member_id', _familyId)
        .listen((_) {
          if (_firstMembershipSnapshot) {
            _firstMembershipSnapshot = false;
            return;
          }
          if (mounted) setState(() => _elders = _elderProfileStream());
        });
    _listenForDoseAlerts();
    _listenForPairingRequests();
    unawaited(_startFamilyPush());
    unawaited(_checkNoResponse());
    _noResponseTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(_checkNoResponse()),
    );
  }

  Stream<List<Map<String, dynamic>>> _elderProfileStream() => _db
      .from('elder_profiles')
      .stream(primaryKey: ['id'])
      .order('created_at', ascending: false);

  Future<void> _startFamilyPush() async {
    final permitted = await widget.alarms.requestFamilyNotifications();
    if (!permitted || !mounted) return;
    await widget.alarms.ensureFamilyNotificationChannel(_language);
    await FamilyPushService.instance.start(
      client: _db,
      alarms: widget.alarms,
      familyId: _familyId,
      language: _language,
    );
  }

  void _listenForPairingRequests() {
    _requestSubscription = _requests.listen((rows) {
      if (_firstRequestSnapshot) {
        _seenRequests.addAll(rows.map((row) => row['id'].toString()));
        _firstRequestSnapshot = false;
        return;
      }
      for (final row in rows) {
        final id = row['id'].toString();
        if (_seenRequests.add(id) && row['status'] == 'pending') {
          unawaited(widget.alarms.showPairingRequest(_language, id));
        }
      }
    });
  }

  Future<void> _checkNoResponse() async {
    if (_checkingNoResponse) return;
    _checkingNoResponse = true;
    try {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final tomorrow = today.add(const Duration(days: 1));
      final meds = List<Map<String, dynamic>>.from(
        await _db.from('medicines').select('id').eq('is_active', true),
      );
      final activeMedicineIds = meds.map((row) => row['id'].toString()).toSet();
      final schedules = List<Map<String, dynamic>>.from(
        await _db
            .from('medicine_schedules')
            .select(
              'id,elder_id,medicine_id,time_local,days_of_week,start_date,end_date',
            )
            .eq('is_active', true),
      );
      final events = List<Map<String, dynamic>>.from(
        await _db
            .from('dose_events')
            .select('schedule_id,due_at')
            .gte('due_at', today.toUtc().toIso8601String())
            .lt('due_at', tomorrow.toUtc().toIso8601String()),
      );
      final recorded = events.map((event) {
        final ms = DateTime.parse(event['due_at'] as String)
            .toUtc()
            .millisecondsSinceEpoch;
        return '${event['schedule_id']}|$ms';
      }).toSet();
      final date = _dateKey(today);
      for (final schedule in schedules) {
        if (!activeMedicineIds.contains(schedule['medicine_id'].toString())) {
          continue;
        }
        final days = (schedule['days_of_week'] as List<dynamic>? ?? const [])
            .map((value) => (value as num).toInt())
            .toSet();
        if (!days.contains(today.weekday)) continue;
        final start = schedule['start_date'] as String? ?? '0000-01-01';
        final end = schedule['end_date'] as String?;
        if (date.compareTo(start) < 0 ||
            (end != null && date.compareTo(end) > 0)) {
          continue;
        }
        final parts = (schedule['time_local'] as String).split(':');
        final due = DateTime(
          today.year,
          today.month,
          today.day,
          int.parse(parts[0]),
          int.parse(parts[1]),
        );
        if (due.isAfter(now.subtract(const Duration(minutes: 5)))) continue;
        final eventId =
            '${schedule['id']}|${due.toUtc().millisecondsSinceEpoch}';
        if (!recorded.contains(eventId) && _seenNoResponse.add(eventId)) {
          unawaited(
            widget.alarms.showFamilyAlert(_language, eventId, noResponse: true),
          );
        }
      }
    } catch (_) {
      // Keep the caregiver screen usable if a background refresh is offline.
    } finally {
      _checkingNoResponse = false;
    }
  }

  void _listenForDoseAlerts() {
    _doseSubscription = _events.listen((rows) {
      unawaited(_notifyRecentDoseEvents(rows));
    });
  }

  Future<void> _notifyRecentDoseEvents(List<Map<String, dynamic>> rows) async {
    final preferences = await SharedPreferences.getInstance();
    final key = 'medicine_buddy_family_alerts_$_familyId';
    final recorded = (preferences.getStringList(key) ?? const <String>[])
        .toSet();
    final now = DateTime.now();
    for (final row in rows) {
      final status = row['status']?.toString();
      if (status != 'not_taken' && status != 'missed') continue;
      final due = DateTime.parse(row['due_at'].toString()).toLocal();
      if (due.isBefore(now.subtract(const Duration(hours: 24)))) continue;
      final id = _doseEventKey(row);
      if (!_seen.add(id) || !recorded.add(id)) continue;
      await widget.alarms.showFamilyAlert(
        _language,
        id,
        noResponse: status == 'missed',
      );
    }
    final ordered = recorded.toList()..sort();
    if (ordered.length > 240) {
      ordered.removeRange(0, ordered.length - 240);
    }
    await preferences.setStringList(key, ordered);
  }

  @override
  void dispose() {
    unawaited(_doseSubscription?.cancel());
    unawaited(_requestSubscription?.cancel());
    unawaited(_membershipSubscription?.cancel());
    _noResponseTimer?.cancel();
    super.dispose();
  }

  Future<void> _addElder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr(_language, 'add_elder')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: tr(_language, 'elder_name')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr(_language, 'back')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: Text(tr(_language, 'add_elder')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null) return;
    if (name.trim().isEmpty) {
      _message(tr(_language, 'name_required'));
      return;
    }
    try {
      final random = Random.secure();
      for (var attempt = 0; attempt < 3; attempt++) {
        final code = _newElderCode(random);
        try {
          await _db.from('elder_profiles').insert({
            'owner_id': _familyId,
            'display_name': name,
            'elder_code': code,
            'timezone': 'Asia/Colombo',
          });
          if (mounted) _message(tr(_language, 'elder_id') + ': $code');
          return;
        } on PostgrestException catch (error) {
          if (error.code != '23505' || attempt == 2) rethrow;
        }
      }
    } catch (error) {
      if (mounted) _message(_friendlyError(error, _language));
    }
  }

  Future<void> _deleteElder(Map<String, dynamic> elder) async {
    final name = elder['display_name'].toString();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_forever_outlined, color: _danger),
        title: Text(tr(_language, 'delete_elder')),
        content: Text(
          tr(_language, 'delete_elder_confirmation').replaceAll('{name}', name),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(_language, 'back')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(_language, 'delete_elder')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _db.from('elder_profiles').delete().eq('id', elder['id']);
      if (mounted) _message(tr(_language, 'elder_deleted'));
    } catch (error) {
      if (mounted) _message(_friendlyError(error, _language));
    }
  }

  Future<void> _createFamilyInvite(Map<String, dynamic> elder) async {
    try {
      final response = await _db.functions.invoke(
        'family-invitations',
        body: {'action': 'create', 'elder_id': elder['id']},
      );
      final result = Map<String, dynamic>.from(response.data as Map);
      final code = result['code']?.toString();
      if (code == null || code.isEmpty) {
        throw StateError(result['error']?.toString() ?? tr(_language, 'error'));
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.group_add_outlined, color: _green),
          title: Text(tr(_language, 'family_invite')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(
                code,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _ink,
                  fontSize: 27,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                tr(_language, 'family_invite_help'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted),
              ),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                Navigator.pop(dialogContext);
                _message(tr(_language, 'copied'));
              },
              icon: const Icon(Icons.copy_rounded),
              label: Text(tr(_language, 'copy_id')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr(_language, 'done')),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) _message(_friendlyError(error, _language));
    }
  }

  Future<void> _joinFamily() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.group_add_outlined, color: _green),
        title: Text(tr(_language, 'join_family')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[A-HJ-NP-Z2-9]')),
            LengthLimitingTextInputFormatter(12),
          ],
          decoration: InputDecoration(
            labelText: tr(_language, 'family_invite_code'),
            hintText: '12 characters',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr(_language, 'back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: Text(tr(_language, 'join_family')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (code == null || code.trim().isEmpty) return;

    try {
      final response = await _db.functions.invoke(
        'family-invitations',
        body: {'action': 'join', 'code': code},
      );
      final result = Map<String, dynamic>.from(response.data as Map);
      final elderName = result['display_name']?.toString();
      if (elderName == null || elderName.isEmpty) {
        throw StateError(result['error']?.toString() ?? tr(_language, 'error'));
      }
      if (!mounted) return;
      setState(() => _elders = _elderProfileStream());
      _message(tr(_language, 'family_joined').replaceAll('{name}', elderName));
    } catch (error) {
      if (mounted) _message(_friendlyError(error, _language));
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _logout() async {
    await FamilyPushService.instance.stop();
    await _db.auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const BuddyLogo(size: 34),
            const SizedBox(width: 10),
            Text(tr(_language, 'family_title')),
          ],
        ),
        actions: [
          LanguageMenu(
            language: _language,
            onChanged: (value) {
              setState(() => _language = value);
              unawaited(FamilyPushService.instance.updateLanguage(value));
            },
          ),
          IconButton(
            tooltip: tr(_language, 'sign_out'),
            onPressed: _logout,
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: StreamBuilder<List<Map<String, dynamic>>>(
            stream: _elders,
            builder: (context, elderSnapshot) {
              final elders =
                  elderSnapshot.data ?? const <Map<String, dynamic>>[];
              final eldersById = {
                for (final elder in elders) elder['id'].toString(): elder,
              };
              return ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  _WelcomePanel(
                    language: _language,
                    subtitle: tr(_language, 'app_subtitle'),
                  ),
                  const SizedBox(height: 17),
                  FilledButton.icon(
                    onPressed: _addElder,
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: Text(tr(_language, 'add_elder')),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(54),
                      backgroundColor: _green,
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: _joinFamily,
                    icon: const Icon(Icons.group_add_outlined),
                    label: Text(tr(_language, 'join_family')),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                    ),
                  ),
                  const SizedBox(height: 22),
                  _SectionHeading(
                    icon: Icons.phonelink_ring_rounded,
                    title: tr(_language, 'pending_approvals'),
                  ),
                  const SizedBox(height: 8),
                  StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _requests,
                    builder: (context, snapshot) {
                      final pending =
                          (snapshot.data ?? const <Map<String, dynamic>>[])
                              .where((item) => item['status'] == 'pending')
                              .toList();
                      if (pending.isEmpty)
                        return _EmptyCard(text: tr(_language, 'no_pending'));
                      return Column(
                        children: [
                          for (final request in pending)
                            PairRequestCard(
                              request: request,
                              elder: eldersById[request['elder_id'].toString()],
                              language: _language,
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 22),
                  _SectionHeading(
                    icon: Icons.people_alt_rounded,
                    title: tr(_language, 'family_title'),
                  ),
                  const SizedBox(height: 8),
                  if (elderSnapshot.hasError)
                    _InfoBox(
                      text: tr(_language, 'error'),
                      icon: Icons.cloud_off_outlined,
                      danger: true,
                    )
                  else if (elderSnapshot.connectionState ==
                          ConnectionState.waiting &&
                      elders.isEmpty)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (elders.isEmpty)
                    _EmptyCard(text: tr(_language, 'no_elders'))
                  else
                    for (final elder in elders)
                      ElderProfileCard(
                        elder: elder,
                        language: _language,
                        canManageFamily:
                            elder['owner_id'].toString() == _familyId,
                        onInvite: () => _createFamilyInvite(elder),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => FamilyElderDetailScreen(
                              elder: elder,
                              language: _language,
                              alarms: widget.alarms,
                              canManageFamily:
                                  elder['owner_id'].toString() == _familyId,
                            ),
                          ),
                        ),
                        onDelete: () => _deleteElder(elder),
                      ),
                  const SizedBox(height: 20),
                  _SectionHeading(
                    icon: Icons.notifications_active_outlined,
                    title: tr(_language, 'family_alerts'),
                  ),
                  const SizedBox(height: 8),
                  StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _events,
                    builder: (context, snapshot) {
                      final rows =
                          (snapshot.data ?? const <Map<String, dynamic>>[])
                              .where((row) => row['status'] == 'not_taken')
                              .take(5)
                              .toList();
                      if (rows.isEmpty)
                        return _EmptyCard(text: tr(_language, 'no_updates'));
                      return Column(
                        children: [
                          for (final row in rows)
                            _InfoBox(
                              text:
                                  '${eldersById[row['elder_id'].toString()]?['display_name'] ?? tr(_language, 'elder_role')} · ${tr(_language, 'not_taken_status')}',
                              icon: Icons.notifications_active_outlined,
                              danger: true,
                            ),
                        ],
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class PairRequestCard extends StatefulWidget {
  const PairRequestCard({
    super.key,
    required this.request,
    required this.elder,
    required this.language,
  });
  final Map<String, dynamic> request;
  final Map<String, dynamic>? elder;
  final String language;

  @override
  State<PairRequestCard> createState() => _PairRequestCardState();
}

class _PairRequestCardState extends State<PairRequestCard> {
  bool _busy = false;

  Future<void> _approve() async {
    setState(() => _busy = true);
    try {
      final response = await _db.functions.invoke(
        'pairing',
        body: {'action': 'approve', 'request_id': widget.request['id']},
      );
      final body = Map<String, dynamic>.from(response.data as Map);
      final code = body['code'] as String?;
      if (code == null)
        throw StateError(
          body['error']?.toString() ?? tr(widget.language, 'error'),
        );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(
            Icons.verified_user_rounded,
            color: _green,
            size: 34,
          ),
          title: Text(tr(widget.language, 'approval_code')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                code,
                style: const TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 7,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                tr(widget.language, 'tell_code'),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr(widget.language, 'done')),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, widget.language))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final approved = widget.request['status'] == 'approved';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const CircleAvatar(
              backgroundColor: _mint,
              child: Icon(Icons.phone_android_rounded, color: _green),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.elder?['display_name']?.toString() ??
                        tr(widget.language, 'elder_role'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    approved
                        ? tr(widget.language, 'approved_waiting')
                        : tr(widget.language, 'new_phone_waiting'),
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            if (!approved)
              FilledButton.tonal(
                onPressed: _busy ? null : _approve,
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(tr(widget.language, 'approve')),
              ),
          ],
        ),
      ),
    );
  }
}

class ElderProfileCard extends StatelessWidget {
  const ElderProfileCard({
    super.key,
    required this.elder,
    required this.language,
    required this.canManageFamily,
    required this.onInvite,
    required this.onTap,
    required this.onDelete,
  });
  final Map<String, dynamic> elder;
  final String language;
  final bool canManageFamily;
  final VoidCallback onInvite;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final code = elder['elder_code']?.toString() ?? '';
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const CircleAvatar(
                radius: 25,
                backgroundColor: _mint,
                child: Icon(Icons.person_rounded, color: _green, size: 28),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      elder['display_name'].toString(),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${tr(language, 'elder_id')}: $code',
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 13,
                        letterSpacing: .5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: tr(language, 'pair_qr'),
                onPressed: code.isEmpty
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (_) => ElderPairingQrDialog(
                          elderName: elder['display_name']?.toString() ?? '',
                          code: code,
                          language: language,
                        ),
                      ),
                icon: const Icon(Icons.qr_code_2_rounded, color: _green),
              ),
              PopupMenuButton<String>(
                tooltip: tr(language, 'more_actions'),
                onSelected: (action) {
                  if (action == 'copy') {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr(language, 'copied'))),
                    );
                  } else if (action == 'invite') {
                    onInvite();
                  } else if (action == 'delete') {
                    onDelete();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'copy',
                    child: Text(tr(language, 'copy_id')),
                  ),
                  if (canManageFamily)
                    PopupMenuItem(
                      value: 'invite',
                      child: Text(tr(language, 'family_invite')),
                    ),
                  if (canManageFamily)
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(tr(language, 'delete_elder')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ElderPairingQrDialog extends StatelessWidget {
  const ElderPairingQrDialog({
    super.key,
    required this.elderName,
    required this.code,
    required this.language,
  });

  final String elderName;
  final String code;
  final String language;

  @override
  Widget build(BuildContext context) => AlertDialog(
    icon: const Icon(Icons.qr_code_2_rounded, color: _green, size: 34),
    title: Text(tr(language, 'pair_qr_title')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (elderName.isNotEmpty)
            Text(
              elderName,
              style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
              textAlign: TextAlign.center,
            ),
          const SizedBox(height: 8),
          Text(tr(language, 'pair_qr_help'), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: QrImageView(
                data: 'MEDICINE_BUDDY_ELDER:$code',
                version: QrVersions.auto,
                size: 196,
                backgroundColor: Colors.white,
                errorCorrectionLevel: QrErrorCorrectLevel.M,
                semanticsLabel: tr(language, 'pair_qr_title'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(tr(language, 'elder_id')),
          SelectableText(
            code,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
              color: _ink,
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: code));
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(tr(language, 'copied'))));
        },
        child: Text(tr(language, 'copy_id')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr(language, 'done')),
      ),
    ],
  );
}

class FamilyElderDetailScreen extends StatefulWidget {
  const FamilyElderDetailScreen({
    super.key,
    required this.elder,
    required this.language,
    required this.alarms,
    required this.canManageFamily,
  });
  final Map<String, dynamic> elder;
  final String language;
  final CloudAlarmService alarms;
  final bool canManageFamily;

  @override
  State<FamilyElderDetailScreen> createState() =>
      _FamilyElderDetailScreenState();
}

class _FamilyElderDetailScreenState extends State<FamilyElderDetailScreen> {
  final _packageImagePicker = ImagePicker();
  late String _language;
  late Future<_FamilyData> _data;
  bool _scanningPackage = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _language = widget.language;
    _data = _load();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _data = _load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<_FamilyData> _load() async {
    final elderId = widget.elder['id'].toString();
    final medicines = List<Map<String, dynamic>>.from(
      await _db
          .from('medicines')
          .select()
          .eq('elder_id', elderId)
          .order('created_at'),
    );
    final schedules = List<Map<String, dynamic>>.from(
      await _db
          .from('medicine_schedules')
          .select()
          .eq('elder_id', elderId)
          .order('time_local'),
    );
    final now = DateTime.now();
    final firstHistoryDay = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 6));
    final events = List<Map<String, dynamic>>.from(
      await _db
          .from('dose_events')
          .select()
          .eq('elder_id', elderId)
          .gte('due_at', firstHistoryDay.toUtc().toIso8601String())
          .lt('due_at', now.toUtc().toIso8601String())
          .order('due_at', ascending: false),
    );
    return _FamilyData(medicines, schedules, events);
  }

  Future<void> _addMedicine() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          MedicineEditorSheet(elder: widget.elder, language: _language),
    );
    if (saved == true && mounted) setState(() => _data = _load());
  }

  Future<void> _editMedicine(Map<String, dynamic> medicine) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MedicineEditorSheet(
        elder: widget.elder,
        language: _language,
        initialMedicine: medicine,
      ),
    );
    if (saved == true && mounted) setState(() => _data = _load());
  }

  Future<void> _deleteMedicine(Map<String, dynamic> medicine) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(medicine['name'].toString()),
        content: Text(tr(_language, 'remove_medicine')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(_language, 'back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr(_language, 'remove')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _db.from('medicines').delete().eq('id', medicine['id']);
      if (mounted) setState(() => _data = _load());
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, _language))),
        );
    }
  }

  Future<void> _verifyPackage(Map<String, dynamic> medicine) async {
    if (_scanningPackage) return;
    setState(() => _scanningPackage = true);
    try {
      final scan = await _capturePackageScan(_packageImagePicker);
      if (scan == null || !mounted) return;
      if (scan.text.isEmpty && scan.barcodes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(_language, 'package_scan_empty'))),
        );
        return;
      }
      final medicineName = medicine['name']?.toString() ?? '';
      final medicineStrength =
          medicine['strength_label']?.toString().trim() ?? '';
      final normalizedName = _normalizePackageText(medicineName);
      final normalizedReadText = _normalizePackageText(scan.text);
      final nameAppears =
          normalizedName.length >= 3 &&
          normalizedReadText.contains(normalizedName);
      final normalizedStrength = _normalizePackageText(medicineStrength);
      final strengthAppears =
          normalizedStrength.isNotEmpty &&
          (' $normalizedReadText ').contains(' $normalizedStrength ');
      final ndcCandidates = scan.barcodes
          .map(_ndcCandidate)
          .whereType<String>()
          .toList();
      final ndc = ndcCandidates.isEmpty ? null : ndcCandidates.first;

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          var lookupBusy = false;
          String? lookupText;
          return StatefulBuilder(
            builder: (dialogContext, updateDialog) => AlertDialog(
              title: Text(tr(_language, 'package_check_title')),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr(_language, 'package_check_privacy'),
                        style: const TextStyle(color: _muted, height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        tr(_language, 'package_check_schedule'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        '$medicineName · ${medicine['dose_label'] ?? ''}',
                        style: const TextStyle(color: _green),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr(_language, 'package_check_read'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        scan.text.isEmpty
                            ? tr(_language, 'package_scan_no_text')
                            : scan.text,
                        style: const TextStyle(color: _muted, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      if (scan.text.isNotEmpty) ...[
                        Text(
                          tr(
                            _language,
                            nameAppears
                                ? 'package_name_found'
                                : 'package_name_not_found',
                          ),
                          style: TextStyle(
                            color: nameAppears ? _green : _danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          medicineStrength.isEmpty
                              ? tr(_language, 'package_strength_not_set')
                              : tr(
                                  _language,
                                  strengthAppears
                                      ? 'package_strength_found'
                                      : 'package_strength_not_found',
                                ),
                          style: TextStyle(
                            color:
                                medicineStrength.isNotEmpty && strengthAppears
                                ? _green
                                : _danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Text(
                        scan.barcodes.isEmpty
                            ? tr(_language, 'package_scan_no_barcode')
                            : '${tr(_language, 'package_scan_barcodes')}: ${scan.barcodes.join(', ')}',
                        style: const TextStyle(color: _muted, fontSize: 13),
                      ),
                      if (ndc != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          tr(_language, 'package_lookup_consent'),
                          style: const TextStyle(color: _muted, height: 1.4),
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          onPressed: lookupBusy
                              ? null
                              : () async {
                                  updateDialog(() => lookupBusy = true);
                                  final result = await _lookupRxNorm(ndc);
                                  if (dialogContext.mounted) {
                                    updateDialog(() {
                                      lookupText = result;
                                      lookupBusy = false;
                                    });
                                  }
                                },
                          icon: lookupBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.search_rounded),
                          label: Text(tr(_language, 'package_lookup_button')),
                        ),
                      ],
                      if (lookupText != null) ...[
                        const SizedBox(height: 8),
                        SelectableText(
                          lookupText!,
                          style: const TextStyle(
                            color: _ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          tr(_language, 'package_nlm_ack'),
                          style: const TextStyle(color: _muted, fontSize: 11),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr(_language, 'package_lookup_currency'),
                          style: const TextStyle(color: _muted, fontSize: 11),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Text(
                        tr(_language, 'package_check_safety'),
                        style: const TextStyle(color: _muted, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(tr(_language, 'done')),
                ),
              ],
            ),
          );
        },
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr(_language, 'scan_failed'))));
      }
    } finally {
      if (mounted) setState(() => _scanningPackage = false);
    }
  }

  Future<String> _lookupRxNorm(String ndc) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      Future<Map<String, dynamic>> getJson(Uri uri) async {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 12));
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final response = await request.close().timeout(
          const Duration(seconds: 12),
        );
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != HttpStatus.ok) {
          throw HttpException('RxNav request failed', uri: uri);
        }
        return jsonDecode(body) as Map<String, dynamic>;
      }

      final identifiers = await getJson(
        Uri.https('rxnav.nlm.nih.gov', '/REST/rxcui.json', {
          'idtype': 'NDC',
          'id': ndc,
        }),
      );
      final idGroup = identifiers['idGroup'] as Map<String, dynamic>?;
      final rawIds = idGroup?['rxnormId'];
      final ids = rawIds is List
          ? rawIds.map((value) => value.toString()).take(3).toList()
          : rawIds is String
          ? <String>[rawIds]
          : <String>[];
      if (ids.isEmpty) return tr(_language, 'package_lookup_not_found');

      final names = <String>[];
      for (final id in ids) {
        final properties = await getJson(
          Uri.https('rxnav.nlm.nih.gov', '/REST/rxcui/$id/properties.json'),
        );
        final name =
            (properties['properties'] as Map<String, dynamic>?)?['name'];
        if (name is String && name.isNotEmpty) names.add(name);
      }
      if (names.isEmpty) return tr(_language, 'package_lookup_not_found');
      return '${tr(_language, 'package_lookup_result')}\n${names.join('\n')}';
    } catch (_) {
      return tr(_language, 'package_lookup_failed');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _editStock(Map<String, dynamic> medicine) async {
    final remaining = TextEditingController(
      text: medicine['stock_remaining']?.toString() ?? '',
    );
    String? errorText;
    try {
      final value = await showDialog<double>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, updateDialog) => AlertDialog(
            title: Text(tr(_language, 'stock_edit')),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${medicine['units_per_dose']} ${medicine['stock_unit']} · ${tr(_language, 'units_per_dose').toLowerCase()}',
                  style: const TextStyle(color: _muted),
                ),
                TextField(
                  controller: remaining,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: tr(_language, 'stock_remaining'),
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorText!,
                    style: const TextStyle(color: Color(0xFFAD4B35)),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(tr(_language, 'back')),
              ),
              FilledButton(
                onPressed: () {
                  final stockText = remaining.text.trim();
                  final stock = double.tryParse(stockText);
                  if (stock == null ||
                      !stock.isFinite ||
                      stock < 0 ||
                      stock > 99999999.99) {
                    updateDialog(() {
                      errorText = tr(_language, 'stock_invalid');
                    });
                    return;
                  }
                  Navigator.pop(dialogContext, stock);
                },
                child: Text(tr(_language, 'save_stock')),
              ),
            ],
          ),
        ),
      );
      if (value == null) return;
      await _db
          .from('medicines')
          .update({'stock_remaining': value})
          .eq('id', medicine['id']);
      if (mounted) {
        setState(() => _data = _load());
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr(_language, 'stock_saved'))));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, _language))),
        );
      }
    } finally {
      remaining.dispose();
    }
  }

  Future<void> _manageFamily() async {
    final elderId = widget.elder['id'].toString();
    List<Map<String, dynamic>> members;
    try {
      members = List<Map<String, dynamic>>.from(
        await _db
            .from('family_members')
            .select('member_id')
            .eq('elder_id', elderId)
            .order('created_at'),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, _language))),
        );
      }
      return;
    }
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: Text(tr(_language, 'manage_family')),
          content: SizedBox(
            width: double.maxFinite,
            child: members.isEmpty
                ? Text(tr(_language, 'no_caregivers'))
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: members.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final member = members[index];
                      final memberId = member['member_id'].toString();
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          '${tr(_language, 'caregiver_label')} ${index + 1}',
                        ),
                        trailing: IconButton(
                          tooltip: tr(_language, 'remove_caregiver'),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                              context: dialogContext,
                              builder: (confirmContext) => AlertDialog(
                                title: Text(tr(_language, 'remove_caregiver')),
                                content: Text(
                                  tr(
                                    _language,
                                    'remove_caregiver_confirmation',
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, false),
                                    child: Text(tr(_language, 'back')),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(confirmContext, true),
                                    child: Text(tr(_language, 'remove')),
                                  ),
                                ],
                              ),
                            );
                            if (confirm != true) return;
                            try {
                              await _db.functions.invoke(
                                'family-invitations',
                                body: {
                                  'action': 'remove',
                                  'elder_id': elderId,
                                  'member_id': memberId,
                                },
                              );
                              updateDialog(
                                () => members.removeWhere(
                                  (row) =>
                                      row['member_id'].toString() == memberId,
                                ),
                              );
                            } catch (error) {
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      _friendlyError(error, _language),
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                          icon: const Icon(
                            Icons.person_remove_outlined,
                            color: _danger,
                          ),
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr(_language, 'done')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.elder['elder_code'].toString();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.elder['display_name'].toString()),
        actions: [
          if (widget.canManageFamily)
            IconButton(
              tooltip: tr(_language, 'manage_family'),
              onPressed: _manageFamily,
              icon: const Icon(Icons.manage_accounts_outlined),
            ),
          LanguageMenu(
            language: _language,
            onChanged: (v) => setState(() => _language = v),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addMedicine,
        backgroundColor: _green,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(tr(_language, 'add_medicine')),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: FutureBuilder<_FamilyData>(
            future: _data,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError)
                return Center(
                  child: _InfoBox(
                    text: _friendlyError(snapshot.error!, _language),
                    icon: Icons.cloud_off_outlined,
                    danger: true,
                  ),
                );
              final data = snapshot.data!;
              final byId = {
                for (final medicine in data.medicines)
                  medicine['id'].toString(): medicine,
              };
              final eventMap = <String, Map<String, dynamic>>{};
              for (final event in data.events) {
                eventMap['${event['schedule_id']}|${DateTime.parse(event['due_at']).toUtc().millisecondsSinceEpoch}'] =
                    event;
              }
              final today = DateTime.now();
              final date = _dateKey(today);
              final history = <_DoseHistoryEntry>[];
              for (var offset = 0; offset < 7; offset++) {
                final historyDay = DateTime(
                  today.year,
                  today.month,
                  today.day - offset,
                );
                final dayKey = _dateKey(historyDay);
                for (final schedule in data.schedules) {
                  final medicine = byId[schedule['medicine_id'].toString()];
                  if (medicine == null ||
                      schedule['is_active'] != true ||
                      medicine['is_active'] != true) {
                    continue;
                  }
                  final days =
                      (schedule['days_of_week'] as List<dynamic>? ?? const [])
                          .map((v) => (v as num).toInt())
                          .toSet();
                  final starts =
                      schedule['start_date'] as String? ?? '0000-01-01';
                  final ends = schedule['end_date'] as String?;
                  if (!days.contains(historyDay.weekday) ||
                      dayKey.compareTo(starts) < 0 ||
                      (ends != null && dayKey.compareTo(ends) > 0)) {
                    continue;
                  }
                  final parts = (schedule['time_local'] as String).split(':');
                  final due = DateTime(
                    historyDay.year,
                    historyDay.month,
                    historyDay.day,
                    int.parse(parts[0]),
                    int.parse(parts[1]),
                  );
                  if (!due.isBefore(
                    today.subtract(const Duration(minutes: 30)),
                  )) {
                    continue;
                  }
                  final event =
                      eventMap['${schedule['id']}|${due.toUtc().millisecondsSinceEpoch}'];
                  history.add(
                    _DoseHistoryEntry(
                      medicine: medicine,
                      due: due,
                      status: event?['status']?.toString() ?? 'missed',
                    ),
                  );
                }
              }
              history.sort((a, b) => b.due.compareTo(a.due));
              final daySchedules =
                  data.schedules.where((row) {
                    final start = row['start_date'] as String? ?? '0000-01-01';
                    final end = row['end_date'] as String?;
                    final days =
                        (row['days_of_week'] as List<dynamic>? ?? const [])
                            .map((v) => (v as num).toInt())
                            .toSet();
                    return row['is_active'] == true &&
                        days.contains(today.weekday) &&
                        date.compareTo(start) >= 0 &&
                        (end == null || date.compareTo(end) <= 0) &&
                        byId[row['medicine_id'].toString()]?['is_active'] ==
                            true;
                  }).toList()..sort(
                    (a, b) => (a['time_local'] as String).compareTo(
                      b['time_local'] as String,
                    ),
                  );
              return RefreshIndicator(
                onRefresh: () async => setState(() => _data = _load()),
                child: ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            const CircleAvatar(
                              backgroundColor: _mint,
                              child: Icon(Icons.badge_outlined, color: _green),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tr(_language, 'elder_id'),
                                    style: const TextStyle(color: _muted),
                                  ),
                                  SelectableText(
                                    code,
                                    style: const TextStyle(
                                      fontSize: 19,
                                      letterSpacing: 1.2,
                                      fontWeight: FontWeight.w800,
                                      color: _ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: code));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(tr(_language, 'copied')),
                                  ),
                                );
                              },
                              icon: const Icon(
                                Icons.copy_rounded,
                                color: _green,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    _SectionHeading(
                      icon: Icons.medication_outlined,
                      title: tr(_language, 'manage'),
                    ),
                    const SizedBox(height: 8),
                    if (data.medicines.isEmpty)
                      _EmptyCard(text: tr(_language, 'add_schedule_info')),
                    for (final medicine in data.medicines)
                      _FamilyMedicineCard(
                        medicine: medicine,
                        schedules: data.schedules
                            .where((s) => s['medicine_id'] == medicine['id'])
                            .toList(),
                        onDelete: () => _deleteMedicine(medicine),
                        onStockTap: () => _editStock(medicine),
                        onEditDetails: () => _editMedicine(medicine),
                        onVerifyPackage: _scanningPackage
                            ? null
                            : () => _verifyPackage(medicine),
                        language: _language,
                      ),
                    const SizedBox(height: 18),
                    _SectionHeading(
                      icon: Icons.today_rounded,
                      title: tr(_language, 'today'),
                    ),
                    const SizedBox(height: 8),
                    if (daySchedules.isEmpty)
                      _EmptyCard(text: tr(_language, 'no_schedule')),
                    for (final schedule in daySchedules)
                      _FamilyDoseRow(
                        medicine: byId[schedule['medicine_id'].toString()]!,
                        schedule: schedule,
                        event:
                            eventMap['${schedule['id']}|${DateTime(today.year, today.month, today.day, int.parse((schedule['time_local'] as String).split(':')[0]), int.parse((schedule['time_local'] as String).split(':')[1])).toUtc().millisecondsSinceEpoch}'],
                        language: _language,
                      ),
                    const SizedBox(height: 18),
                    _SectionHeading(
                      icon: Icons.history_rounded,
                      title: tr(_language, 'history'),
                    ),
                    const SizedBox(height: 8),
                    if (history.isEmpty)
                      _EmptyCard(text: tr(_language, 'no_history')),
                    for (final entry in history.take(35))
                      _FamilyHistoryRow(entry: entry, language: _language),
                    const SizedBox(height: 18),
                    FamilyPostsPanel(
                      elderId: widget.elder['id'].toString(),
                      language: _language,
                      canPost: true,
                    ),
                    const SizedBox(height: 22),
                    SafetyNote(language: _language),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FamilyData {
  const _FamilyData(this.medicines, this.schedules, this.events);
  final List<Map<String, dynamic>> medicines;
  final List<Map<String, dynamic>> schedules;
  final List<Map<String, dynamic>> events;
}

class _PackageScan {
  const _PackageScan({required this.text, required this.barcodes});
  final String text;
  final List<String> barcodes;
}

Future<_PackageScan?> _capturePackageScan(ImagePicker picker) async {
  final photo = await picker.pickImage(
    source: ImageSource.camera,
    maxWidth: 2000,
    imageQuality: 90,
  );
  if (photo == null) return null;
  final input = InputImage.fromFilePath(photo.path);
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final barcodeScanner = BarcodeScanner(formats: const [BarcodeFormat.all]);
  try {
    final recognized = await recognizer.processImage(input);
    var barcodes = <String>[];
    try {
      final decoded = await barcodeScanner.processImage(input);
      barcodes = decoded
          .map((barcode) => barcode.rawValue?.trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList();
    } catch (_) {
      // Keep the OCR comparison available if barcode decoding is unavailable.
    }
    return _PackageScan(text: recognized.text.trim(), barcodes: barcodes);
  } finally {
    try {
      await recognizer.close();
    } catch (_) {
      // Continue to release the barcode scanner and temporary image.
    }
    try {
      await barcodeScanner.close();
    } catch (_) {
      // The native scanner may already have closed after an OCR failure.
    }
    try {
      await File(photo.path).delete();
    } catch (_) {
      // ImagePicker owns the temporary file if the platform blocks deletion.
    }
  }
}

String _normalizePackageText(String value) => value
    .toLowerCase()
    .replaceAll('µg', 'mcg')
    .replaceAll('μg', 'mcg')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .replaceAllMapped(RegExp(r'(\d)([a-z])'), (m) => '${m[1]} ${m[2]}')
    .replaceAllMapped(RegExp(r'([a-z])(\d)'), (m) => '${m[1]} ${m[2]}')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String? _ndcCandidate(String barcode) {
  final value = barcode.trim();
  if (RegExp(r'^\d{11}$').hasMatch(value)) return value;
  if (RegExp(r'^\d{4,5}-\d{3,4}-\d{1,2}$').hasMatch(value)) return value;
  return null;
}

class FamilyPostsPanel extends StatefulWidget {
  const FamilyPostsPanel({
    super.key,
    required this.elderId,
    required this.language,
    required this.canPost,
  });

  final String elderId;
  final String language;
  final bool canPost;

  @override
  State<FamilyPostsPanel> createState() => _FamilyPostsPanelState();
}

class _FamilyPostsPanelState extends State<FamilyPostsPanel> {
  final _text = TextEditingController();
  List<Map<String, dynamic>> _posts = [];
  bool _loading = true;
  bool _posting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _db
          .from('family_posts')
          .select('id, author_id, body, created_at')
          .eq('elder_id', widget.elderId)
          .order('created_at', ascending: false)
          .limit(30);
      if (!mounted) return;
      setState(() => _posts = List<Map<String, dynamic>>.from(rows));
    } catch (_) {
      if (mounted)
        setState(() => _error = tr(widget.language, 'family_post_error'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _post() async {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    if (body.length > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(widget.language, 'family_post_too_long'))),
      );
      return;
    }
    final userId = _db.auth.currentUser?.id;
    if (userId == null) return;
    setState(() => _posting = true);
    try {
      await _db.from('family_posts').insert({
        'elder_id': widget.elderId,
        'author_id': userId,
        'body': body,
      });
      _text.clear();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(widget.language, 'family_posted'))),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr(widget.language, 'error'));
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> post) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(tr(widget.language, 'family_post_delete_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(tr(widget.language, 'back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(tr(widget.language, 'family_post_delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _db
          .from('family_posts')
          .delete()
          .eq('id', post['id'].toString())
          .eq('author_id', _db.auth.currentUser!.id);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(widget.language, 'family_post_deleted'))),
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = tr(widget.language, 'error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _db.auth.currentUser?.id;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _SectionHeading(
                    icon: Icons.forum_outlined,
                    title: tr(widget.language, 'family_posts'),
                  ),
                ),
                IconButton(
                  tooltip: tr(widget.language, 'retry'),
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              tr(widget.language, 'family_posts_help'),
              style: const TextStyle(color: _muted, height: 1.35),
            ),
            const SizedBox(height: 7),
            Text(
              tr(widget.language, 'family_posts_private'),
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
            if (widget.canPost) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                maxLength: 500,
                maxLines: 2,
                minLines: 1,
                decoration: InputDecoration(
                  hintText: tr(widget.language, 'family_post_hint'),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: _posting ? null : _post,
                  icon: const Icon(Icons.send_rounded),
                  label: Text(tr(widget.language, 'family_post_send')),
                  style: FilledButton.styleFrom(backgroundColor: _green),
                ),
              ),
            ],
            if (_loading && _posts.isEmpty)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _InfoBox(
                text: _error!,
                icon: Icons.cloud_off_outlined,
                danger: true,
              )
            else if (_posts.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(tr(widget.language, 'family_post_empty')),
              )
            else
              for (final post in _posts)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(post['body'].toString()),
                  subtitle: Text(
                    '${tr(widget.language, 'family_post_author')} · ${_formatPostTime(context, post['created_at'].toString())}',
                  ),
                  trailing: post['author_id'] == currentUserId
                      ? IconButton(
                          tooltip: tr(widget.language, 'family_post_delete'),
                          onPressed: () => _delete(post),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: _muted,
                          ),
                        )
                      : null,
                ),
          ],
        ),
      ),
    );
  }
}

String _formatPostTime(BuildContext context, String raw) {
  final date = DateTime.parse(raw).toLocal();
  final time =
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  return '${MaterialLocalizations.of(context).formatMediumDate(date)} · ${_formatTime(context, time)}';
}

class _DoseHistoryEntry {
  const _DoseHistoryEntry({
    required this.medicine,
    required this.due,
    required this.status,
  });
  final Map<String, dynamic> medicine;
  final DateTime due;
  final String status;
}

class _FamilyHistoryRow extends StatelessWidget {
  const _FamilyHistoryRow({required this.entry, required this.language});
  final _DoseHistoryEntry entry;
  final String language;

  @override
  Widget build(BuildContext context) {
    final taken = entry.status == 'taken';
    final missed = entry.status == 'missed';
    final color = taken ? _green : const Color(0xFFAD4B35);
    final time =
        '${entry.due.hour.toString().padLeft(2, '0')}:${entry.due.minute.toString().padLeft(2, '0')}';
    final status = taken
        ? tr(language, 'taken_status')
        : missed
        ? tr(language, 'missed')
        : tr(language, 'not_taken_status');
    return Card(
      child: ListTile(
        leading: Icon(
          taken ? Icons.check_circle_outline : Icons.error_outline,
          color: color,
          size: 28,
        ),
        title: Text(
          entry.medicine['name'].toString(),
          style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
        ),
        subtitle: Text(
          '${MaterialLocalizations.of(context).formatMediumDate(entry.due)} · ${_formatTime(context, time)}',
        ),
        trailing: Text(
          status,
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class _FamilyMedicineCard extends StatelessWidget {
  const _FamilyMedicineCard({
    required this.medicine,
    required this.schedules,
    required this.onDelete,
    required this.onStockTap,
    required this.onEditDetails,
    required this.onVerifyPackage,
    required this.language,
  });
  final Map<String, dynamic> medicine;
  final List<Map<String, dynamic>> schedules;
  final VoidCallback onDelete;
  final VoidCallback onStockTap;
  final VoidCallback onEditDetails;
  final VoidCallback? onVerifyPackage;
  final String language;

  @override
  Widget build(BuildContext context) {
    final activeSchedules =
        schedules.where((row) => row['is_active'] == true).toList()..sort(
          (a, b) =>
              (a['time_local'] as String).compareTo(b['time_local'] as String),
        );
    final times = activeSchedules
        .map((row) => _formatTime(context, row['time_local'] as String))
        .join(' · ');
    final remaining = (medicine['stock_remaining'] as num?)?.toDouble();
    final unitsPerDose = (medicine['units_per_dose'] as num?)?.toDouble();
    final stockUnit = medicine['stock_unit']?.toString() ?? '';
    final estimatedDays = remaining == null || unitsPerDose == null
        ? null
        : _estimateStockDays(remaining, unitsPerDose, activeSchedules);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
        child: Row(
          children: [
            const CircleAvatar(
              backgroundColor: _mint,
              child: Icon(Icons.medication_rounded, color: _green),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    medicine['name'].toString(),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  if ((medicine['strength_label']?.toString() ?? '')
                      .trim()
                      .isNotEmpty)
                    Text(
                      medicine['strength_label'].toString(),
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  Text(
                    medicine['dose_label'].toString(),
                    style: const TextStyle(
                      color: _green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if ((medicine['dosage_form']?.toString() ?? 'unspecified') !=
                      'unspecified')
                    Text(
                      tr(language, 'form_${medicine['dosage_form']}'),
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  if ((medicine['food_instruction'] as String? ?? '')
                      .isNotEmpty)
                    Text(
                      '${tr(language, 'food_prefix')}: ${medicine['food_instruction']}',
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  if (times.isNotEmpty)
                    Text(
                      times,
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  if ((medicine['instructions'] as String? ?? '').isNotEmpty)
                    Text(
                      medicine['instructions'],
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  if (remaining != null)
                    Text(
                      tr(language, 'stock_left')
                          .replaceAll('{amount}', _formatStockAmount(remaining))
                          .replaceAll('{unit}', stockUnit),
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (estimatedDays != null)
                    Text(
                      tr(
                        language,
                        'stock_days_left',
                      ).replaceAll('{days}', estimatedDays.floor().toString()),
                      style: const TextStyle(color: _muted, fontSize: 13),
                    ),
                  if (estimatedDays != null && estimatedDays <= 5)
                    Text(
                      tr(language, 'stock_low'),
                      style: const TextStyle(
                        color: Color(0xFFAD4B35),
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  TextButton.icon(
                    onPressed: onEditDetails,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tr(language, 'edit_medicine_details')),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: onVerifyPackage,
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: Text(tr(language, 'verify_package')),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
            if (remaining != null)
              IconButton(
                tooltip: tr(language, 'stock_edit'),
                onPressed: onStockTap,
                icon: const Icon(Icons.inventory_2_outlined, color: _green),
              ),
            IconButton(
              tooltip: tr(language, 'remove_tooltip'),
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, color: _muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FamilyDoseRow extends StatelessWidget {
  const _FamilyDoseRow({
    required this.medicine,
    required this.schedule,
    required this.event,
    required this.language,
  });
  final Map<String, dynamic> medicine;
  final Map<String, dynamic> schedule;
  final Map<String, dynamic>? event;
  final String language;

  @override
  Widget build(BuildContext context) {
    final time = schedule['time_local'] as String;
    final dueParts = time.split(':');
    final now = DateTime.now();
    final due = DateTime(
      now.year,
      now.month,
      now.day,
      int.parse(dueParts[0]),
      int.parse(dueParts[1]),
    );
    final noResponse =
        event == null &&
        due.isBefore(now.subtract(const Duration(minutes: 30)));
    final status = event?['status'] == 'taken'
        ? tr(language, 'taken_status')
        : event?['status'] == 'not_taken'
        ? tr(language, 'not_taken_status')
        : event?['status'] == 'missed'
        ? tr(language, 'no_response')
        : noResponse
        ? tr(language, 'no_response')
        : tr(language, 'up_next');
    final color =
        event?['status'] == 'not_taken' ||
            event?['status'] == 'missed' ||
            noResponse
        ? const Color(0xFFAD4B35)
        : _green;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: _mint,
          child: Text(
            _formatTime(context, time),
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: _green,
            ),
          ),
        ),
        title: Text(
          medicine['name'].toString(),
          style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
        ),
        subtitle: Text(medicine['dose_label'].toString()),
        trailing: Text(
          status,
          textAlign: TextAlign.end,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}

class MedicineEditorSheet extends StatefulWidget {
  const MedicineEditorSheet({
    super.key,
    required this.elder,
    required this.language,
    this.initialMedicine,
  });
  final Map<String, dynamic> elder;
  final String language;
  final Map<String, dynamic>? initialMedicine;

  @override
  State<MedicineEditorSheet> createState() => _MedicineEditorSheetState();
}

class _MedicineEditorSheetState extends State<MedicineEditorSheet> {
  final _form = GlobalKey<FormState>();
  final _imagePicker = ImagePicker();
  final _name = TextEditingController();
  final _strength = TextEditingController();
  final _dose = TextEditingController();
  final _instructions = TextEditingController();
  final _foodInstruction = TextEditingController();
  final _stockRemaining = TextEditingController();
  final _unitsPerDose = TextEditingController();
  final _stockUnit = TextEditingController();
  final _times = <TimeOfDay>[TimeOfDay.now()];
  final _days = <int>{1, 2, 3, 4, 5, 6, 7};
  String _dosageForm = 'unspecified';
  DateTime _startDate = DateTime.now();
  DateTime? _endDate;
  String? _lastScanText;
  bool _scanning = false;
  bool _busy = false;

  bool get _isEditing => widget.initialMedicine != null;

  @override
  void initState() {
    super.initState();
    final medicine = widget.initialMedicine;
    if (medicine == null) return;
    _name.text = medicine['name']?.toString() ?? '';
    _strength.text = medicine['strength_label']?.toString() ?? '';
    _dose.text = medicine['dose_label']?.toString() ?? '';
    _dosageForm = medicine['dosage_form']?.toString() ?? 'unspecified';
    _foodInstruction.text = medicine['food_instruction']?.toString() ?? '';
    _instructions.text = medicine['instructions']?.toString() ?? '';
    _stockRemaining.text = medicine['stock_remaining']?.toString() ?? '';
    _unitsPerDose.text = medicine['units_per_dose']?.toString() ?? '';
    _stockUnit.text = medicine['stock_unit']?.toString() ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _strength.dispose();
    _dose.dispose();
    _instructions.dispose();
    _foodInstruction.dispose();
    _stockRemaining.dispose();
    _unitsPerDose.dispose();
    _stockUnit.dispose();
    super.dispose();
  }

  Future<void> _chooseTime(int index) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _times[index],
    );
    if (picked != null) setState(() => _times[index] = picked);
  }

  Future<void> _chooseScheduleDate({required bool isStart}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _startDate : (_endDate ?? _startDate),
      firstDate: isStart ? DateTime(2000) : _startDate,
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate != null && _endDate!.isBefore(picked)) _endDate = null;
      } else {
        _endDate = picked;
      }
    });
  }

  Future<void> _scanLabel() async {
    try {
      final photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2000,
        imageQuality: 90,
      );
      if (photo == null || !mounted) return;
      setState(() => _scanning = true);
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      String text;
      try {
        final result = await recognizer.processImage(
          InputImage.fromFilePath(photo.path),
        );
        text = result.text.trim();
      } finally {
        try {
          await recognizer.close();
        } finally {
          try {
            await File(photo.path).delete();
          } catch (_) {
            // The image picker owns this temporary file if it cannot be removed.
          }
        }
      }
      if (!mounted) return;
      if (text.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(widget.language, 'scan_no_text'))),
        );
        return;
      }
      final suggested = _suggestMedicineFields(text);
      final name = TextEditingController(text: suggested['name']);
      final strength = TextEditingController(text: suggested['strength']);
      try {
        final accepted = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(tr(widget.language, 'scan_review_title')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(widget.language, 'scan_review_warning'),
                    style: const TextStyle(color: _muted, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: name,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'medicine_name'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: strength,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'strength_label'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    tr(widget.language, 'scan_read_text'),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 5),
                  SelectableText(
                    text,
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(tr(widget.language, 'back')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(tr(widget.language, 'scan_use_fields')),
              ),
            ],
          ),
        );
        if (accepted == true && mounted) {
          setState(() {
            _name.text = name.text.trim();
            _strength.text = strength.text.trim();
            _lastScanText = text;
          });
        }
      } finally {
        name.dispose();
        strength.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(widget.language, 'scan_failed'))),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final hasStock =
        _stockRemaining.text.trim().isNotEmpty ||
        _unitsPerDose.text.trim().isNotEmpty ||
        _stockUnit.text.trim().isNotEmpty;
    final stockRemaining = double.tryParse(_stockRemaining.text.trim());
    final unitsPerDose = double.tryParse(_unitsPerDose.text.trim());
    final stockUnit = _stockUnit.text.trim();
    if (hasStock &&
        (stockRemaining == null ||
            !stockRemaining.isFinite ||
            stockRemaining < 0 ||
            stockRemaining > 99999999.99 ||
            unitsPerDose == null ||
            !unitsPerDose.isFinite ||
            unitsPerDose <= 0 ||
            unitsPerDose > 99999999.99 ||
            stockUnit.isEmpty ||
            stockUnit.length > 24)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(widget.language, 'stock_fields_required'))),
      );
      return;
    }
    if (!_isEditing && _days.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr(widget.language, 'days_required'))),
      );
      return;
    }
    setState(() => _busy = true);
    final elderId = widget.elder['id'].toString();
    final ownerId = _db.auth.currentUser!.id;
    String? medicineId;
    try {
      final medicineValues = {
        'name': _name.text.trim(),
        'strength_label': _strength.text.trim(),
        'dose_label': _dose.text.trim(),
        'dosage_form': _dosageForm,
        'food_instruction': _foodInstruction.text.trim(),
        'instructions': _instructions.text.trim(),
        'stock_remaining': hasStock ? stockRemaining : null,
        'units_per_dose': hasStock ? unitsPerDose : null,
        'stock_unit': hasStock ? stockUnit : null,
      };
      if (_isEditing) {
        await _db
            .from('medicines')
            .update(medicineValues)
            .eq('id', widget.initialMedicine!['id']);
      } else {
        final medicine = await _db
            .from('medicines')
            .insert({
              ...medicineValues,
              'owner_id': ownerId,
              'elder_id': elderId,
              'is_active': true,
            })
            .select('id')
            .single();
        medicineId = medicine['id'].toString();
        final scheduleRows = _times
            .map(
              (time) => {
                'owner_id': ownerId,
                'elder_id': elderId,
                'medicine_id': medicineId,
                'time_local':
                    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00',
                'days_of_week': _days.toList()..sort(),
                'start_date': _dateKey(_startDate),
                'end_date': _endDate == null ? null : _dateKey(_endDate!),
                'is_active': true,
              },
            )
            .toList();
        await _db.from('medicine_schedules').insert(scheduleRows);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              widget.language,
              _isEditing ? 'medicine_details_saved' : 'medicine_saved',
            ),
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (medicineId != null) {
        try {
          await _db.from('medicines').delete().eq('id', medicineId);
        } catch (_) {}
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, widget.language))),
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: .92,
      minChildSize: .75,
      maxChildSize: .98,
      expand: false,
      builder: (context, scrollController) => Container(
        decoration: const BoxDecoration(
          color: _canvas,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: ListView(
          controller: scrollController,
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.viewInsetsOf(context).bottom + 24,
          ),
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: _line,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              tr(
                widget.language,
                _isEditing ? 'edit_medicine' : 'add_medicine',
              ),
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            const SizedBox(height: 16),
            Form(
              key: _form,
              child: Column(
                children: [
                  TextFormField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'medicine_name'),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? tr(widget.language, 'medicine_required')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _strength,
                    textCapitalization: TextCapitalization.none,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'strength_label'),
                      hintText: tr(widget.language, 'strength_example'),
                      helperText: tr(widget.language, 'strength_help'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _dose,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'dose'),
                      hintText: tr(widget.language, 'dose_example'),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? tr(widget.language, 'medicine_required')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _dosageForm,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'dosage_form'),
                    ),
                    items: [
                      for (final form in [
                        'unspecified',
                        'tablet',
                        'capsule',
                        'liquid',
                        'other',
                      ])
                        DropdownMenuItem(
                          value: form,
                          child: Text(tr(widget.language, 'form_$form')),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _dosageForm = value);
                            }
                          },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _foodInstruction,
                    minLines: 1,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'food_instruction'),
                      helperText: tr(widget.language, 'food_instruction_help'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _busy || _scanning ? null : _scanLabel,
                      icon: _scanning
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.document_scanner_outlined),
                      label: Text(
                        tr(
                          widget.language,
                          _scanning ? 'scan_working' : 'scan_label',
                        ),
                      ),
                    ),
                  ),
                  if (_lastScanText != null) ...[
                    const SizedBox(height: 8),
                    Card(
                      color: _mint,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr(widget.language, 'scan_read_text'),
                              style: const TextStyle(
                                color: _ink,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 5),
                            SelectableText(_lastScanText!),
                          ],
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _instructions,
                    minLines: 1,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'instructions'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _SectionHeading(
              icon: Icons.inventory_2_outlined,
              title: tr(widget.language, 'stock_tracker'),
            ),
            const SizedBox(height: 5),
            Text(
              tr(widget.language, 'stock_explanation'),
              style: const TextStyle(color: _muted, height: 1.35),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _stockRemaining,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr(widget.language, 'stock_remaining'),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _unitsPerDose,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'units_per_dose'),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _stockUnit,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: tr(widget.language, 'stock_unit'),
                    ),
                  ),
                ),
              ],
            ),
            if (!_isEditing) ...[
              const SizedBox(height: 20),
              _SectionHeading(
                icon: Icons.schedule_rounded,
                title: tr(widget.language, 'time'),
              ),
              for (var index = 0; index < _times.length; index++)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.alarm_rounded, color: _green),
                    title: Text(
                      _times[index].format(context),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    onTap: () => _chooseTime(index),
                    trailing: _times.length == 1
                        ? const Icon(Icons.edit_outlined, color: _muted)
                        : IconButton(
                            onPressed: () =>
                                setState(() => _times.removeAt(index)),
                            icon: const Icon(
                              Icons.remove_circle_outline,
                              color: _muted,
                            ),
                          ),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: () => setState(() => _times.add(TimeOfDay.now())),
                icon: const Icon(Icons.add),
                label: Text(tr(widget.language, 'add_time')),
              ),
              const SizedBox(height: 14),
              _SectionHeading(
                icon: Icons.date_range_rounded,
                title: tr(widget.language, 'schedule_dates'),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _chooseScheduleDate(isStart: true),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(
                      '${tr(widget.language, 'start_date')}: ${MaterialLocalizations.of(context).formatMediumDate(_startDate)}',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _chooseScheduleDate(isStart: false),
                    icon: const Icon(Icons.event_available_outlined),
                    label: Text(
                      _endDate == null
                          ? tr(widget.language, 'end_date')
                          : '${tr(widget.language, 'end_date')}: ${MaterialLocalizations.of(context).formatMediumDate(_endDate!)}',
                    ),
                  ),
                  if (_endDate != null)
                    IconButton(
                      tooltip: tr(widget.language, 'clear_end_date'),
                      onPressed: () => setState(() => _endDate = null),
                      icon: const Icon(Icons.close_rounded),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _SectionHeading(
                icon: Icons.event_repeat_rounded,
                title: tr(widget.language, 'schedule_days'),
              ),
              Wrap(
                spacing: 7,
                runSpacing: 6,
                children: [
                  for (var day = 1; day <= 7; day++)
                    FilterChip(
                      label: Text(tr(widget.language, _dayKey(day))),
                      selected: _days.contains(day),
                      onSelected: (value) => setState(
                        () => value ? _days.add(day) : _days.remove(day),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 22),
            ],
            FilledButton.icon(
              onPressed: _busy || _scanning ? null : _save,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.save_rounded),
              label: Text(
                tr(
                  widget.language,
                  _isEditing ? 'update_medicine' : 'save_medicine',
                ),
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                backgroundColor: _green,
                textStyle: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 12),
            SafetyNote(language: widget.language),
          ],
        ),
      ),
    );
  }
}

class ElderEntryScreen extends StatefulWidget {
  const ElderEntryScreen({
    super.key,
    required this.language,
    required this.alarms,
  });
  final String language;
  final CloudAlarmService alarms;

  @override
  State<ElderEntryScreen> createState() => _ElderEntryScreenState();
}

class _ElderEntryScreenState extends State<ElderEntryScreen> {
  bool _loading = true;
  String? _error;
  String? _userId;
  String? _elderId;
  String? _elderName;
  String? _requestId;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      var user = _db.auth.currentUser;
      if (user != null && user.email != null) {
        await FamilyPushService.instance.stop();
        await _db.auth.signOut();
        user = null;
      }
      if (user == null) {
        final response = await _db.auth.signInAnonymously();
        user = response.user;
      }
      if (user == null) throw StateError(tr(widget.language, 'no_anon'));
      _userId = user.id;
      final linked = await _db
          .from('elder_devices')
          .select('elder_id')
          .eq('auth_user_id', user.id)
          .maybeSingle();
      if (linked != null) {
        _elderId = linked['elder_id'].toString();
        final profile = await _db
            .from('elder_profiles')
            .select('display_name')
            .eq('id', _elderId!)
            .maybeSingle();
        _elderName = profile?['display_name']?.toString();
      } else {
        final preferences = await SharedPreferences.getInstance();
        _requestId = preferences.getString('pair_request_${user.id}');
        final previousElderId = preferences.getString(
          'medicine_buddy_last_elder_id',
        );
        if (previousElderId != null) {
          await preferences.remove('medicine_buddy_snapshot_$previousElderId');
          await preferences.remove('medicine_buddy_pending_$previousElderId');
          await preferences.remove('medicine_buddy_last_elder_id');
        }
        // A family member may have revoked this phone while it was offline.
        // Clear locally scheduled reminders when the server confirms it is no
        // longer paired, so an old regimen does not continue after reconnect.
        await widget.alarms.refresh([], [], widget.language);
      }
    } catch (error) {
      _error =
          error.toString().contains('anonymous') ||
              error.toString().contains('Anonymous')
          ? tr(widget.language, 'no_anon')
          : _friendlyError(error, widget.language);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _paired(String elderId) async {
    final profile = await _db
        .from('elder_profiles')
        .select('display_name')
        .eq('id', elderId)
        .maybeSingle();
    if (!mounted) return;
    setState(() {
      _elderId = elderId;
      _elderName = profile?['display_name']?.toString();
      _requestId = null;
    });
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('medicine_buddy_last_elder_id', elderId);
    if (_userId != null) await preferences.remove('pair_request_$_userId');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return Scaffold(
        appBar: AppBar(title: Text(tr(widget.language, 'elder_role'))),
        body: const Center(child: CircularProgressIndicator()),
      );
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr(widget.language, 'elder_role'))),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 48, color: _muted),
                const SizedBox(height: 14),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, color: _ink),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _prepare,
                  child: Text(tr(widget.language, 'retry')),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_elderId != null && _userId != null) {
      return ElderHomeScreen(
        elderId: _elderId!,
        userId: _userId!,
        elderName: _elderName ?? tr(widget.language, 'elder_role'),
        language: widget.language,
        alarms: widget.alarms,
      );
    }
    return ElderPairingScreen(
      language: widget.language,
      userId: _userId!,
      requestId: _requestId,
      onRequestChanged: (id) => setState(() => _requestId = id),
      onPaired: _paired,
    );
  }
}

class ElderPairingScreen extends StatefulWidget {
  const ElderPairingScreen({
    super.key,
    required this.language,
    required this.userId,
    required this.requestId,
    required this.onRequestChanged,
    required this.onPaired,
  });
  final String language;
  final String userId;
  final String? requestId;
  final ValueChanged<String?> onRequestChanged;
  final ValueChanged<String> onPaired;

  @override
  State<ElderPairingScreen> createState() => _ElderPairingScreenState();
}

class _ElderPairingScreenState extends State<ElderPairingScreen> {
  final _elderCode = TextEditingController();
  final _approvalCode = TextEditingController();
  String? _requestId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _requestId = widget.requestId;
  }

  @override
  void dispose() {
    _elderCode.dispose();
    _approvalCode.dispose();
    super.dispose();
  }

  Future<void> _request() async {
    if (_elderCode.text.trim().isEmpty) {
      setState(() => _error = tr(widget.language, 'enter_id'));
      return;
    }
    await _run(() async {
      final result = await _db.functions.invoke(
        'pairing',
        body: {
          'action': 'request',
          'elder_code': _elderCode.text.trim().toUpperCase(),
        },
      );
      final body = Map<String, dynamic>.from(result.data as Map);
      final id = body['request_id']?.toString();
      if (id == null)
        throw StateError(
          body['error']?.toString() ?? tr(widget.language, 'error'),
        );
      _requestId = id;
      widget.onRequestChanged(id);
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('pair_request_${widget.userId}', id);
    });
  }

  Future<void> _scanFamilyQr() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ElderPairingQrScannerScreen(language: widget.language),
      ),
    );
    if (!mounted || code == null) return;
    _elderCode.text = code;
    await _request();
  }

  Future<void> _complete() async {
    if (_requestId == null) {
      setState(() => _error = tr(widget.language, 'pairing_sent'));
      return;
    }
    await _run(() async {
      final result = await _db.functions.invoke(
        'pairing',
        body: {
          'action': 'complete',
          'request_id': _requestId,
          'code': _approvalCode.text.trim(),
        },
      );
      final body = Map<String, dynamic>.from(result.data as Map);
      final elderId = body['elder_id']?.toString();
      if (elderId == null)
        throw StateError(
          body['error']?.toString() ?? tr(widget.language, 'error'),
        );
      widget.onPaired(elderId);
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted)
        setState(() => _error = _friendlyError(error, widget.language));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final requested = _requestId != null;
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.language, 'elder_role'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(24),
            shrinkWrap: true,
            children: [
              const Center(child: BuddyLogo(size: 76)),
              const SizedBox(height: 18),
              Text(
                tr(widget.language, 'pair_phone'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 22),
              if (!requested) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _scanFamilyQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: Text(tr(widget.language, 'scan_family_qr')),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    foregroundColor: _green,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _elderCode,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 12,
                  decoration: InputDecoration(
                    labelText: tr(widget.language, 'enter_id'),
                    prefixIcon: const Icon(Icons.badge_outlined),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _request,
                  icon: const Icon(Icons.send_rounded),
                  label: Text(tr(widget.language, 'request_access')),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: _green,
                  ),
                ),
              ] else ...[
                _InfoBox(
                  text: tr(widget.language, 'pairing_sent'),
                  icon: Icons.hourglass_top_rounded,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _approvalCode,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 28,
                    letterSpacing: 8,
                    fontWeight: FontWeight.w800,
                  ),
                  decoration: InputDecoration(
                    labelText: tr(widget.language, 'enter_code'),
                  ),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _complete,
                  icon: const Icon(Icons.link_rounded),
                  label: Text(tr(widget.language, 'connect')),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: _green,
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.remove('pair_request_${widget.userId}');
                          setState(() {
                            _requestId = null;
                            _approvalCode.clear();
                          });
                          widget.onRequestChanged(null);
                        },
                  child: Text(tr(widget.language, 'back')),
                ),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(14),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_error != null)
                _InfoBox(
                  text: _error!,
                  icon: Icons.error_outline,
                  danger: true,
                ),
              const SizedBox(height: 22),
              SafetyNote(language: widget.language),
            ],
          ),
        ),
      ),
    );
  }
}

String? _elderCodeFromPairingQr(String? rawValue) {
  const prefix = 'MEDICINE_BUDDY_ELDER:';
  final value = rawValue?.trim().toUpperCase();
  if (value == null || !value.startsWith(prefix)) return null;
  final code = value.substring(prefix.length);
  return RegExp(r'^[A-HJ-NP-Z2-9]{12}$').hasMatch(code) ? code : null;
}

class ElderPairingQrScannerScreen extends StatefulWidget {
  const ElderPairingQrScannerScreen({super.key, required this.language});

  final String language;

  @override
  State<ElderPairingQrScannerScreen> createState() =>
      _ElderPairingQrScannerScreenState();
}

class _ElderPairingQrScannerScreenState
    extends State<ElderPairingQrScannerScreen> {
  bool _handled = false;
  bool _invalidQrSeen = false;

  void _onDetect(mobile_scanner.BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final rawValue = barcode.rawValue;
      final code = _elderCodeFromPairingQr(rawValue);
      if (code != null) {
        _handled = true;
        Navigator.of(context).pop(code);
        return;
      }
      if (rawValue != null && rawValue.trim().isNotEmpty && !_invalidQrSeen) {
        setState(() => _invalidQrSeen = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr(widget.language, 'scan_family_qr'))),
    body: Stack(
      fit: StackFit.expand,
      children: [
        mobile_scanner.MobileScanner(onDetect: _onDetect),
        Align(
          alignment: Alignment.bottomCenter,
          child: SafeArea(
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .72),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                tr(
                  widget.language,
                  _invalidQrSeen
                      ? 'invalid_pairing_qr'
                      : 'scan_pairing_instructions',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class ElderHomeScreen extends StatefulWidget {
  const ElderHomeScreen({
    super.key,
    required this.elderId,
    required this.userId,
    required this.elderName,
    required this.language,
    required this.alarms,
  });
  final String elderId;
  final String userId;
  final String elderName;
  final String language;
  final CloudAlarmService alarms;

  @override
  State<ElderHomeScreen> createState() => _ElderHomeScreenState();
}

class _ElderHomeScreenState extends State<ElderHomeScreen> {
  late String _language;
  bool _loading = true;
  bool _busy = false;
  bool _offlineMode = false;
  String? _error;
  List<Map<String, dynamic>> _medicines = [];
  List<Map<String, dynamic>> _schedules = [];
  List<Map<String, dynamic>> _events = [];

  String get _snapshotKey => 'medicine_buddy_snapshot_${widget.elderId}';
  String get _pendingKey => 'medicine_buddy_pending_${widget.elderId}';

  @override
  void initState() {
    super.initState();
    _language = widget.language;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      await _syncPendingResponses();
      final medicines = List<Map<String, dynamic>>.from(
        await _db
            .from('medicines')
            .select()
            .eq('elder_id', widget.elderId)
            .eq('is_active', true),
      );
      final schedules = List<Map<String, dynamic>>.from(
        await _db
            .from('medicine_schedules')
            .select()
            .eq('elder_id', widget.elderId)
            .eq('is_active', true),
      );
      final now = DateTime.now();
      final day = DateTime(now.year, now.month, now.day);
      final events = List<Map<String, dynamic>>.from(
        await _db
            .from('dose_events')
            .select()
            .eq('elder_id', widget.elderId)
            .gte('due_at', day.toUtc().toIso8601String())
            .lt(
              'due_at',
              day.add(const Duration(days: 1)).toUtc().toIso8601String(),
            ),
      );
      if (!mounted) return;
      setState(() {
        _medicines = medicines;
        _schedules = schedules;
        _events = events;
        _loading = false;
        _offlineMode = false;
      });
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        _snapshotKey,
        jsonEncode({
          'medicines': medicines,
          'schedules': schedules,
          'events': events,
        }),
      );
      await widget.alarms.refresh(
        schedules,
        events,
        _language,
        medicines: medicines,
      );
    } catch (error) {
      try {
        final preferences = await SharedPreferences.getInstance();
        final cached = preferences.getString(_snapshotKey);
        if (cached != null) {
          final snapshot = jsonDecode(cached) as Map<String, dynamic>;
          final medicines = List<Map<String, dynamic>>.from(
            snapshot['medicines'] as List,
          );
          final schedules = List<Map<String, dynamic>>.from(
            snapshot['schedules'] as List,
          );
          final cachedEvents = List<Map<String, dynamic>>.from(
            snapshot['events'] as List,
          );
          final events = _mergeDoseEvents(
            cachedEvents,
            _queuedDoseResponses(preferences),
          );
          if (mounted) {
            setState(() {
              _medicines = medicines;
              _schedules = schedules;
              _events = events;
              _loading = false;
              _offlineMode = true;
              _error = tr(_language, 'offline_cached');
            });
          }
          await widget.alarms.refresh(
            schedules,
            events,
            _language,
            medicines: medicines,
          );
          return;
        }
      } catch (_) {
        // Fall through to the regular connection message below.
      }
      if (mounted) {
        setState(() {
          _error = _friendlyError(error, _language);
          _loading = false;
          _offlineMode = false;
        });
      }
    }
  }

  Future<void> _syncPendingResponses() async {
    final preferences = await SharedPreferences.getInstance();
    final rows = _queuedDoseResponses(preferences);
    if (rows.isEmpty) return;
    for (final row in rows) {
      await _db
          .from('dose_events')
          .upsert(row, onConflict: 'schedule_id,due_at');
    }
    final cached = preferences.getString(_snapshotKey);
    if (cached != null) {
      try {
        final snapshot = jsonDecode(cached) as Map<String, dynamic>;
        final events = _mergeDoseEvents(
          List<Map<String, dynamic>>.from(snapshot['events'] as List),
          rows,
        );
        await preferences.setString(
          _snapshotKey,
          jsonEncode({...snapshot, 'events': events}),
        );
      } catch (_) {
        // The server remains the source of truth if an old cache is malformed.
      }
    }
    await preferences.remove(_pendingKey);
  }

  List<Map<String, dynamic>> _queuedDoseResponses(
    SharedPreferences preferences,
  ) {
    final raw = preferences.getString(_pendingKey);
    if (raw == null) return [];
    try {
      return List<Map<String, dynamic>>.from(jsonDecode(raw) as List);
    } catch (_) {
      return [];
    }
  }

  Future<void> _respond(_ElderDose dose, String status) async {
    setState(() => _busy = true);
    final response = <String, dynamic>{
      'elder_id': widget.elderId,
      'medicine_id': dose.medicine['id'],
      'schedule_id': dose.schedule['id'],
      'due_at': dose.due.toUtc().toIso8601String(),
      'status': status,
      'responded_at': DateTime.now().toUtc().toIso8601String(),
      'responded_by': _db.auth.currentUser?.id,
    };
    try {
      await _db
          .from('dose_events')
          .upsert(response, onConflict: 'schedule_id,due_at');
      await _load();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                _language,
                status == 'taken' ? 'taken_status' : 'not_taken_status',
              ),
            ),
          ),
        );
    } catch (error) {
      if (_isNetworkUnavailable(error)) {
        try {
          final preferences = await SharedPreferences.getInstance();
          final pending = _queuedDoseResponses(preferences)
            ..removeWhere(
              (row) => _doseEventKey(row) == _doseEventKey(response),
            )
            ..add(response);
          await preferences.setString(_pendingKey, jsonEncode(pending));
          final events = _mergeDoseEvents(_events, [response]);
          await preferences.setString(
            _snapshotKey,
            jsonEncode({
              'medicines': _medicines,
              'schedules': _schedules,
              'events': events,
            }),
          );
          if (mounted) {
            setState(() {
              _events = events;
              _offlineMode = true;
              _error = tr(_language, 'offline_saved');
            });
          }
          await widget.alarms.refresh(
            _schedules,
            events,
            _language,
            medicines: _medicines,
          );
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr(_language, 'offline_saved'))),
            );
          }
        } catch (storageError) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_friendlyError(storageError, _language))),
            );
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_friendlyError(error, _language))),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _isNetworkUnavailable(Object error) {
    if (error is SocketException || error is TimeoutException) return true;
    final message = error.toString().toLowerCase();
    return const [
      'failed host lookup',
      'connection refused',
      'connection reset',
      'network is unreachable',
      'connection timed out',
      'clientexception',
      'connection closed',
      'not connected to internet',
    ].any(message.contains);
  }

  Future<void> _enableReminders() async {
    final allowed = await widget.alarms.requestPermissions();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          allowed
              ? tr(_language, 'reminders_enabled')
              : tr(_language, 'allow_notifications'),
        ),
      ),
    );
  }

  Future<void> _openBatterySettings() async {
    try {
      await _systemSettingsChannel.invokeMethod<void>(
        'openBatteryOptimizationSettings',
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr(_language, 'battery_settings_unavailable')),
          ),
        );
      }
    }
  }

  List<_ElderDose> _todayDoses() {
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final key = _dateKey(day);
    final weekday = day.weekday;
    final meds = {
      for (final medicine in _medicines) medicine['id'].toString(): medicine,
    };
    final eventMap = <String, Map<String, dynamic>>{};
    for (final event in _events) {
      final due = DateTime.parse(event['due_at'] as String)
          .toUtc()
          .millisecondsSinceEpoch;
      eventMap['${event['schedule_id']}|$due'] = event;
    }
    final items = <_ElderDose>[];
    for (final schedule in _schedules) {
      final medicine = meds[schedule['medicine_id'].toString()];
      if (medicine == null) continue;
      final days = (schedule['days_of_week'] as List<dynamic>? ?? const [])
          .map((v) => (v as num).toInt())
          .toSet();
      final start = schedule['start_date'] as String? ?? '0000-01-01';
      final end = schedule['end_date'] as String?;
      if (!days.contains(weekday) ||
          key.compareTo(start) < 0 ||
          (end != null && key.compareTo(end) > 0))
        continue;
      final parts = (schedule['time_local'] as String).split(':');
      final due = DateTime(
        day.year,
        day.month,
        day.day,
        int.parse(parts[0]),
        int.parse(parts[1]),
      );
      final event =
          eventMap['${schedule['id']}|${due.toUtc().millisecondsSinceEpoch}'];
      items.add(_ElderDose(schedule, medicine, due, event));
    }
    items.sort((a, b) => a.due.compareTo(b.due));
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final doses = _todayDoses();
    final next = doses
        .where((dose) => dose.event == null && dose.due.isAfter(DateTime.now()))
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const BuddyLogo(size: 34),
            const SizedBox(width: 10),
            Flexible(
              child: Text(widget.elderName, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          LanguageMenu(
            language: _language,
            onChanged: (value) {
              setState(() => _language = value);
              unawaited(
                widget.alarms.refresh(
                  _schedules,
                  _events,
                  value,
                  medicines: _medicines,
                ),
              );
            },
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: _loading && _medicines.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(18),
                    children: [
                      Card(
                        color: _ink,
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(_language, 'today'),
                                style: const TextStyle(
                                  color: Color(0xFFC5DDD0),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                next == null
                                    ? tr(_language, 'all_done')
                                    : tr(_language, 'up_next'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (next != null) ...[
                                const SizedBox(height: 5),
                                Text(
                                  '${next.medicine['name']} · ${_formatTime(context, next.schedule['time_local'] as String)}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                  ),
                                ),
                                Text(
                                  next.medicine['dose_label'].toString(),
                                  style: const TextStyle(
                                    color: Color(0xFFD9ECE1),
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.tonalIcon(
                        onPressed: _enableReminders,
                        icon: const Icon(Icons.notifications_active_outlined),
                        label: Text(tr(_language, 'enable_reminders')),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                      ),
                      const SizedBox(height: 9),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(_language, 'battery_help_text'),
                                style: const TextStyle(
                                  color: _muted,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextButton.icon(
                                onPressed: _openBatterySettings,
                                icon: const Icon(Icons.battery_saver_outlined),
                                label: Text(tr(_language, 'battery_help')),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      _SectionHeading(
                        icon: Icons.medication_outlined,
                        title: tr(_language, 'today'),
                      ),
                      const SizedBox(height: 8),
                      if (_error != null)
                        _InfoBox(
                          text: _error!,
                          icon: Icons.cloud_off_outlined,
                          danger: !_offlineMode,
                        ),
                      if (doses.isEmpty)
                        _EmptyCard(text: tr(_language, 'no_schedule')),
                      for (final dose in doses)
                        ElderDoseCard(
                          dose: dose,
                          language: _language,
                          busy: _busy,
                          onTaken: () => _respond(dose, 'taken'),
                          onNotTaken: () => _respond(dose, 'not_taken'),
                        ),
                      const SizedBox(height: 18),
                      FamilyPostsPanel(
                        elderId: widget.elderId,
                        language: _language,
                        canPost: false,
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: EdgeInsets.all(17),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.favorite_outline_rounded,
                                color: _green,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  tr(_language, 'elder_safety'),
                                  style: TextStyle(color: _muted, height: 1.4),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _ElderDose {
  const _ElderDose(this.schedule, this.medicine, this.due, this.event);
  final Map<String, dynamic> schedule;
  final Map<String, dynamic> medicine;
  final DateTime due;
  final Map<String, dynamic>? event;
}

class ElderDoseCard extends StatelessWidget {
  const ElderDoseCard({
    super.key,
    required this.dose,
    required this.language,
    required this.onTaken,
    required this.onNotTaken,
    required this.busy,
  });
  final _ElderDose dose;
  final String language;
  final VoidCallback onTaken;
  final VoidCallback onNotTaken;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final status = dose.event?['status']?.toString();
    final form = dose.medicine['dosage_form']?.toString() ?? 'unspecified';
    final foodInstruction = dose.medicine['food_instruction']?.toString() ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: _mint,
                  child: const Icon(
                    Icons.medication_rounded,
                    color: _green,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        dose.medicine['name'].toString(),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      Text(
                        dose.medicine['dose_label'].toString(),
                        style: const TextStyle(
                          fontSize: 17,
                          color: _green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  _formatTime(context, dose.schedule['time_local'] as String),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
              ],
            ),
            if (form != 'unspecified') ...[
              const SizedBox(height: 8),
              Text(
                tr(language, 'form_$form'),
                style: const TextStyle(color: _muted, fontSize: 15),
              ),
            ],
            if (foodInstruction.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '${tr(language, 'food_prefix')}: $foodInstruction',
                style: const TextStyle(
                  color: _ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if ((dose.medicine['instructions'] as String? ?? '')
                .isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                dose.medicine['instructions'],
                style: const TextStyle(color: _muted, fontSize: 15),
              ),
            ],
            const SizedBox(height: 15),
            if (status == 'taken')
              _InfoBox(
                text: tr(language, 'taken_status'),
                icon: Icons.check_circle_outline_rounded,
              )
            else if (status == 'not_taken')
              _InfoBox(
                text: tr(language, 'not_taken_status'),
                icon: Icons.info_outline_rounded,
                danger: true,
              )
            else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: busy ? null : onTaken,
                      icon: const Icon(Icons.check_rounded),
                      label: Text(tr(language, 'took_it')),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: _green,
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : onNotTaken,
                      icon: const Icon(Icons.close_rounded),
                      label: Text(tr(language, 'not_taken')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        foregroundColor: _ink,
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class LanguageMenu extends StatelessWidget {
  const LanguageMenu({
    super.key,
    required this.language,
    required this.onChanged,
  });
  final String language;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: tr(language, 'language'),
    initialValue: language,
    onSelected: (value) {
      _appLanguage.value = value;
      onChanged(value);
      unawaited(
        SharedPreferences.getInstance().then(
          (preferences) =>
              preferences.setString('medicine_buddy_language', value),
        ),
      );
    },
    itemBuilder: (context) => const [
      PopupMenuItem(value: 'en', child: Text('English')),
      PopupMenuItem(value: 'si', child: Text('සිංහල')),
      PopupMenuItem(value: 'ta', child: Text('தமிழ்')),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.language_rounded),
          const SizedBox(width: 3),
          Text(
            language.toUpperCase(),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    ),
  );
}

class SafetyNote extends StatelessWidget {
  const SafetyNote({super.key, required this.language});
  final String language;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: const Color(0xFFE9F1EF),
      borderRadius: BorderRadius.circular(17),
    ),
    padding: const EdgeInsets.all(14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.health_and_safety_outlined, color: _green, size: 20),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            tr(language, 'safety'),
            style: const TextStyle(fontSize: 13, color: _ink, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

class BuddyLogo extends StatelessWidget {
  const BuddyLogo({super.key, this.size = 48});
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(painter: _BuddyLogoPainter()),
  );
}

class _BuddyLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 64;
    canvas.save();
    canvas.scale(scale);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 64, 64),
        const Radius.circular(17),
      ),
      Paint()..color = _ink,
    );
    final heart = Path()
      ..moveTo(32, 52)
      ..cubicTo(28, 48, 13.5, 37, 13.5, 25.5)
      ..cubicTo(13.5, 14.5, 27, 11, 32, 21.5)
      ..cubicTo(37, 11, 50.5, 14.5, 50.5, 25.5)
      ..cubicTo(50.5, 37, 36, 48, 32, 52)
      ..close();
    canvas.drawPath(heart, Paint()..color = const Color(0xFFB8E7CB));
    canvas.save();
    canvas.translate(32, 37);
    canvas.rotate(-34 * pi / 180);
    canvas.translate(-32, -37);
    final pill = Path()
      ..moveTo(27, 27)
      ..lineTo(37, 27)
      ..arcToPoint(const Offset(44, 34), radius: const Radius.circular(7))
      ..lineTo(44, 47)
      ..arcToPoint(const Offset(37, 54), radius: const Radius.circular(7))
      ..lineTo(27, 54)
      ..arcToPoint(const Offset(20, 47), radius: const Radius.circular(7))
      ..lineTo(20, 34)
      ..arcToPoint(const Offset(27, 27), radius: const Radius.circular(7))
      ..close();
    canvas.drawPath(pill, Paint()..color = Colors.white);
    final greenHalf = Path()
      ..moveTo(32, 27)
      ..lineTo(37, 27)
      ..arcToPoint(const Offset(44, 34), radius: const Radius.circular(7))
      ..lineTo(44, 40.5)
      ..lineTo(32, 40.5)
      ..close();
    canvas.drawPath(greenHalf, Paint()..color = _green);
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _WelcomePanel extends StatelessWidget {
  const _WelcomePanel({required this.language, required this.subtitle});
  final String language;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Card(
    color: _ink,
    child: Padding(
      padding: const EdgeInsets.all(19),
      child: Row(
        children: [
          const BuddyLogo(size: 55),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(language, 'welcome'),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(color: Color(0xFFD4E7DE), height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.icon, required this.title});
  final IconData icon;
  final String title;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 20, color: _green),
      const SizedBox(width: 8),
      Text(
        title,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          color: _ink,
          fontSize: 17,
        ),
      ),
    ],
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          const Icon(Icons.spa_outlined, color: _muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(color: _muted, height: 1.35),
            ),
          ),
        ],
      ),
    ),
  );
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({required this.text, required this.icon, this.danger = false});
  final String text;
  final IconData icon;
  final bool danger;
  @override
  Widget build(BuildContext context) {
    final color = danger ? const Color(0xFFAD4B35) : _green;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: danger ? const Color(0xFFFFF0EC) : _mint,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: danger ? const Color(0xFF733527) : _ink,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _newElderCode(Random random) {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  return List.generate(
    12,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

Map<String, String> _suggestMedicineFields(String rawText) {
  final lines = rawText
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  final strengthPattern = RegExp(
    r'\b\d+(?:[.,]\d+)?\s*(?:mcg|µg|μg|mg|ml|g|iu|%)(?:\s*/\s*\d+(?:[.,]\d+)?\s*(?:mcg|µg|μg|mg|ml|g|iu|%))?',
    caseSensitive: false,
  );
  for (final line in lines) {
    final match = strengthPattern.firstMatch(line);
    if (match == null) continue;
    var name = line.substring(0, match.start).trim();
    if (name.isEmpty) {
      name = lines.firstWhere(
        (candidate) =>
            candidate != line && RegExp(r'[A-Za-z]{3,}').hasMatch(candidate),
        orElse: () => '',
      );
    }
    return {
      'name': name.replaceAll(RegExp(r'^[\s:;,.\-]+|[\s:;,.\-]+$'), ''),
      'strength': line.substring(match.start).trim(),
    };
  }
  final name = lines.firstWhere(
    (line) => RegExp(r'[A-Za-z]{3,}').hasMatch(line),
    orElse: () => '',
  );
  return {'name': name, 'strength': ''};
}

String _dateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

int? _estimateStockDays(
  double remaining,
  double unitsPerDose,
  List<Map<String, dynamic>> schedules,
) {
  if (remaining <= 0) return 0;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final nowMinutes = now.hour * 60 + now.minute;

  // Forecast against the actual schedule, including start/end dates, so short
  // courses do not get treated as if they continued at the same weekly rate.
  for (var offset = 0; offset < 3660; offset++) {
    final day = today.add(Duration(days: offset));
    final dayKey = _dateKey(day);
    for (final schedule in schedules) {
      final days = (schedule['days_of_week'] as List<dynamic>? ?? const [])
          .map((value) => (value as num).toInt())
          .toSet();
      final starts = schedule['start_date'] as String? ?? '0000-01-01';
      final ends = schedule['end_date'] as String?;
      if (!days.contains(day.weekday) ||
          dayKey.compareTo(starts) < 0 ||
          (ends != null && dayKey.compareTo(ends) > 0)) {
        continue;
      }

      final timeParts = (schedule['time_local'] as String).split(':');
      final scheduledMinutes =
          int.parse(timeParts[0]) * 60 + int.parse(timeParts[1]);
      if (offset == 0 && scheduledMinutes <= nowMinutes) continue;

      remaining -= unitsPerDose;
      if (remaining <= 0) {
        // Same-day doses still represent today's supply; later dates count
        // the calendar days until the scheduled stock runs out.
        return offset == 0 ? 1 : offset;
      }
    }
  }
  return null;
}

String _formatStockAmount(double amount) {
  if (amount == amount.roundToDouble()) return amount.toInt().toString();
  return amount
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

String _doseEventKey(Map<String, dynamic> event) =>
    '${event['schedule_id']}|${DateTime.parse(event['due_at'] as String).toUtc().millisecondsSinceEpoch}';

List<Map<String, dynamic>> _mergeDoseEvents(
  List<Map<String, dynamic>> current,
  List<Map<String, dynamic>> updates,
) {
  final byDose = {for (final event in current) _doseEventKey(event): event};
  for (final event in updates) {
    byDose[_doseEventKey(event)] = event;
  }
  return byDose.values.toList();
}

String _dayKey(int day) => switch (day) {
  1 => 'mon',
  2 => 'tue',
  3 => 'wed',
  4 => 'thu',
  5 => 'fri',
  6 => 'sat',
  _ => 'sun',
};

String _formatTime(BuildContext context, String raw) {
  final parts = raw.split(':');
  return TimeOfDay(
    hour: int.parse(parts[0]),
    minute: int.parse(parts[1]),
  ).format(context);
}

String _friendlyError(Object error, String language) {
  if (error is AuthException) return error.message;
  if (error is PostgrestException) return error.message;
  final text = error.toString();
  final start = text.indexOf('{"error"');
  if (start >= 0)
    return text
        .substring(start)
        .replaceAll(RegExp(r'[{}"]'), '')
        .replaceAll('error:', '')
        .trim();
  return text.replaceFirst('Exception: ', '').replaceFirst('Bad state: ', '');
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
