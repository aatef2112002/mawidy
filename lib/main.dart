import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:url_launcher/url_launcher.dart';
import 'firebase_options.dart';

String get clinicId {
  final q = Uri.base.queryParameters['clinic'];
  if (q != null && q.trim().isNotEmpty) return q.trim();
  return 'demo';
}

const priceNormal = 100;
const priceUrgent = 150;

const stWaiting = 'متوقع';
const stConfirmed = 'مؤكد';
const stCame = 'جاء';
const stNoShow = 'لم يحضر';

const dayNames = {
  1: 'الاثنين',
  2: 'الثلاثاء',
  3: 'الأربعاء',
  4: 'الخميس',
  5: 'الجمعة',
  6: 'السبت',
  7: 'الأحد',
};

String todayKey() {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

class ClinicConfig {
  final String name;
  final String ownerUid;
  final int startHour;
  final int endHour;
  final int step;
  final List<int> offDays;
  final List<String> blocked;

  const ClinicConfig({
    this.name = 'عيادة د. أحمد',
    this.ownerUid = '',
    this.startHour = 16,
    this.endHour = 21,
    this.step = 15,
    this.offDays = const [],
    this.blocked = const [],
  });

  factory ClinicConfig.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return ClinicConfig(
      name: m['name'] as String? ?? 'عيادة',
      ownerUid: m['ownerUid'] as String? ?? '',
      startHour: m['startHour'] as int? ?? 16,
      endHour: m['endHour'] as int? ?? 21,
      step: m['step'] as int? ?? 15,
      offDays: (m['offDays'] as List?)?.cast<int>() ?? const [],
      blocked: (m['blocked'] as List?)?.cast<String>() ?? const [],
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'ownerUid': ownerUid,
        'startHour': startHour,
        'endHour': endHour,
        'step': step,
        'offDays': offDays,
        'blocked': blocked,
      };

  ClinicConfig copyWith({
    String? name,
    String? ownerUid,
    int? startHour,
    int? endHour,
    int? step,
    List<int>? offDays,
    List<String>? blocked,
  }) =>
      ClinicConfig(
        name: name ?? this.name,
        ownerUid: ownerUid ?? this.ownerUid,
        startHour: startHour ?? this.startHour,
        endHour: endHour ?? this.endHour,
        step: step ?? this.step,
        offDays: offDays ?? this.offDays,
        blocked: blocked ?? this.blocked,
      );

  List<String> get slots {
    final out = <String>[];
    var minutes = startHour * 60;
    final end = endHour * 60;
    while (minutes < end && out.length < 1000) {
      final h = (minutes ~/ 60) % 24;
      final m = minutes % 60;
      out.add('${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}');
      minutes += step;
    }
    return out;
  }
}

class Booking {
  final String id;
  final String name;
  final String phone;
  final String time;
  final bool urgent;
  final String status;

  Booking({
    required this.id,
    required this.name,
    required this.phone,
    required this.time,
    required this.urgent,
    required this.status,
  });

  factory Booking.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? {};
    return Booking(
      id: d.id,
      name: m['name'] as String? ?? '',
      phone: m['phone'] as String? ?? '',
      time: m['time'] as String? ?? '',
      urgent: m['urgent'] as bool? ?? false,
      status: m['status'] as String? ?? stWaiting,
    );
  }
}

DocumentReference<Map<String, dynamic>> get clinicRef =>
    FirebaseFirestore.instance.collection('clinics').doc(clinicId);

CollectionReference<Map<String, dynamic>> get bookingsRef =>
    clinicRef.collection('bookings');

CollectionReference<Map<String, dynamic>> get slotsRef =>
    clinicRef.collection('slots');

String slotKey(String day, String time) => '${day}_$time';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  runApp(const MawidyApp());
}

class MawidyApp extends StatelessWidget {
  const MawidyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'موعدي',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F766E)),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
      ),
      home: const RootPage(),
    );
  }
}

class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          index: _index,
          children: const [BookingPage(), AdminPage()],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.event_available_outlined),
              selectedIcon: Icon(Icons.event_available),
              label: 'احجز'),
          NavigationDestination(
              icon: Icon(Icons.lock_outline),
              selectedIcon: Icon(Icons.lock),
              label: 'العيادة'),
        ],
      ),
    );
  }
}

class BookingPage extends StatelessWidget {
  const BookingPage({super.key});

  Future<void> _book(
      BuildContext context, ClinicConfig cfg, String time, bool urgent) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 20,
          bottom: MediaQuery.of(c).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Text('$time · ${urgent ? 'مستعجل' : 'عادي'}',
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('الكشف ${urgent ? priceUrgent : priceNormal} جنيه',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 18),
            TextField(
              controller: name,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'الاسم',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(
                labelText: 'رقم الموبايل',
                prefixIcon: Icon(Icons.phone_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text('تأكيد الحجز'),
              ),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (name.text.trim().isEmpty || phone.text.trim().isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('اكتب الاسم والرقم')));
      }
      return;
    }
    final day = todayKey();
    await bookingsRef.add({
      'name': name.text.trim(),
      'phone': phone.text.trim(),
      'time': time,
      'urgent': urgent,
      'status': stWaiting,
      'day': day,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await slotsRef.doc(slotKey(day, time)).set({
      'time': time,
      'day': day,
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.check_circle, color: Color(0xFF0F766E), size: 56),
        title: const Text('تم الحجز'),
        content: Text(
            '$time\nباسم ${name.text.trim()}\n\nهيوصلك تأكيد من العيادة قبل الميعاد',
            textAlign: TextAlign.center),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('تمام'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: clinicRef.snapshots(),
      builder: (context, clinicSnap) {
        if (clinicSnap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final cdata = clinicSnap.data;
        if (cdata == null || !cdata.exists) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('العيادة دي مش موجودة', textAlign: TextAlign.center),
            ),
          );
        }
        final cfg = ClinicConfig.fromDoc(clinicSnap.data!);
        final day = todayKey();
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: slotsRef.where('day', isEqualTo: day).snapshots(),
          builder: (context, slotSnap) {
            final taken = (slotSnap.data?.docs ?? [])
                .map((d) => (d.data()['time'] as String?) ?? '')
                .toSet();
            final isOff = cfg.offDays.contains(DateTime.now().weekday);
            final free = cfg.slots
                .where((s) => !taken.contains(s) && !cfg.blocked.contains(s))
                .toList();
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _header(cfg, isOff, free.length),
                const SizedBox(height: 16),
                if (isOff)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(28),
                      child: Column(
                        children: [
                          Icon(Icons.beach_access,
                              size: 40, color: Colors.grey),
                          SizedBox(height: 10),
                          Text('العيادة إجازة النهاردة'),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      const Text('اختار ميعادك',
                          style: TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w800)),
                      const Spacer(),
                      Text('${free.length} متاح',
                          style: const TextStyle(color: Colors.grey)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...cfg.slots.map((t) {
                    final isTaken =
                        taken.contains(t) || cfg.blocked.contains(t);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(color: Colors.grey.shade200),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Container(
                                width: 62,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 6),
                                decoration: BoxDecoration(
                                  color: isTaken
                                      ? Colors.grey.shade100
                                      : const Color(0xFFF0FDFA),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  t,
                                  textAlign: TextAlign.center,
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: isTaken
                                        ? Colors.grey
                                        : const Color(0xFF134E4A),
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (isTaken)
                                const Text('محجوز',
                                    style: TextStyle(color: Colors.grey))
                              else ...[
                                _typeButton('عادي $priceNormal', false,
                                    () => _book(context, cfg, t, false)),
                                const SizedBox(width: 8),
                                _typeButton('مستعجل $priceUrgent', true,
                                    () => _book(context, cfg, t, true)),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ],
            );
          },
        );
      },
    );
  }

  Widget _header(ClinicConfig cfg, bool isOff, int free) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [Color(0xFF0F766E), Color(0xFF134E4A)],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
      ),
      child: Column(
        children: [
          Text(cfg.name,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('من ${cfg.startHour}:00 لـ ${cfg.endHour}:00',
              style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              isOff ? 'العيادة إجازة النهاردة' : '$free ميعاد متاح النهاردة',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeButton(String label, bool urgent, VoidCallback onTap) {
    return Material(
      color: urgent ? const Color(0xFFFEF3C7) : const Color(0xFFCCFBF1),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color:
                    urgent ? const Color(0xFF92400E) : const Color(0xFF134E4A),
              )),
        ),
      ),
    );
  }
}

class AdminPage extends StatelessWidget {
  const AdminPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, authSnap) {
        if (authSnap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final user = authSnap.data;
        if (user == null) return const AuthForm();
        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: clinicRef.snapshots(),
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snap.data;
            if (data == null || !data.exists) {
              return _claimScreen(context, user, null);
            }
            final cfg = ClinicConfig.fromDoc(snap.data!);
            if (cfg.ownerUid.isEmpty) {
              return _claimScreen(context, user, cfg);
            }
            if (cfg.ownerUid != user.uid) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.block, size: 48, color: Colors.red),
                    const SizedBox(height: 12),
                    const Text('الحساب ده مش صاحب العيادة دي'),
                    const SizedBox(height: 16),
                    OutlinedButton(
                      onPressed: () => FirebaseAuth.instance.signOut(),
                      child: const Text('خروج'),
                    ),
                  ],
                ),
              );
            }
            return const ClinicDashboard();
          },
        );
      },
    );
  }

  Widget _claimScreen(
      BuildContext context, User user, ClinicConfig? cfg) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.verified_user, size: 48, color: Color(0xFF0F766E)),
          const SizedBox(height: 12),
          Text('العيادة دي لسه مش مربوطة بحساب',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          const Text('لو انت صاحبها، اربطها بحسابك دلوقتي ومحدش غيرك هيشوف حجوزاتها.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 13)),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () async {
              if (cfg == null) {
                await clinicRef.set(
                    ClinicConfig(ownerUid: user.uid).toMap());
              } else {
                await clinicRef.update({'ownerUid': user.uid});
              }
            },
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Text('اربط العيادة بحسابي'),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => FirebaseAuth.instance.signOut(),
            child: const Text('خروج'),
          ),
        ],
      ),
    );
  }
}

class AuthForm extends StatefulWidget {
  const AuthForm({super.key});

  @override
  State<AuthForm> createState() => _AuthFormState();
}

class _AuthFormState extends State<AuthForm> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _signup = false;
  bool _busy = false;
  String? _error;

  String _msg(String code) {
    switch (code) {
      case 'wrong-password':
      case 'invalid-credential':
      case 'user-not-found':
        return 'الإيميل أو الباسورد غلط';
      case 'email-already-in-use':
        return 'الإيميل ده متسجل، جرّب تدخل';
      case 'weak-password':
        return 'الباسورد لازم ٦ حروف أو أكتر';
      case 'invalid-email':
        return 'الإيميل مش صحيح';
      default:
        return 'حصل خطأ، جرّب تاني';
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_signup) {
        await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: _email.text.trim(),
          password: _pass.text,
        );
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _email.text.trim(),
          password: _pass.text,
        );
      }
    } on FirebaseAuthException catch (e) {
      setState(() => _error = _msg(e.code));
    } catch (_) {
      setState(() => _error = 'حصل خطأ، جرّب تاني');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.local_hospital_outlined,
                  size: 56, color: Color(0xFF0F766E)),
              const SizedBox(height: 10),
              const Text('دخول العيادة',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(_signup ? 'اعمل حساب للعيادة' : 'ادخل بحساب العيادة',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey, fontSize: 13)),
              const SizedBox(height: 20),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'الإيميل',
                  prefixIcon: Icon(Icons.email_outlined),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pass,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'الباسورد',
                  prefixIcon: Icon(Icons.lock_outline),
                  border: OutlineInputBorder(),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.red, fontSize: 13)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: _busy
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(_signup ? 'إنشاء الحساب' : 'دخول'),
                ),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _signup = !_signup;
                          _error = null;
                        }),
                child: Text(
                    _signup ? 'عندك حساب؟ ادخل' : 'معندكش حساب؟ اعمل واحد'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ClinicDashboard extends StatefulWidget {
  const ClinicDashboard({super.key});

  @override
  State<ClinicDashboard> createState() => _ClinicDashboardState();
}

class _ClinicDashboardState extends State<ClinicDashboard> {
  Future<void> _sendWhatsApp(Booking b, ClinicConfig cfg) async {
    final phone = b.phone.replaceAll(RegExp(r'[^0-9]'), '');
    final full = phone.startsWith('20') ? phone : '20$phone';
    final text = 'أهلاً ${b.name}، بنأكد حجزك في ${cfg.name} الساعة ${b.time}. '
        'لو مش هتقدر تيجي قولنا عشان نحجز لغيرك.';
    final uri =
        Uri.parse('https://wa.me/$full?text=${Uri.encodeComponent(text)}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Color _statusColor(String s) {
    switch (s) {
      case stConfirmed:
        return const Color(0xFF0F766E);
      case stCame:
        return const Color(0xFF166534);
      case stNoShow:
        return const Color(0xFFB91C1C);
      default:
        return const Color(0xFF6B7280);
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = todayKey();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: clinicRef.snapshots(),
      builder: (context, clinicSnap) {
        if (!clinicSnap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final cfg = ClinicConfig.fromDoc(clinicSnap.data!);
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: bookingsRef.where('day', isEqualTo: day).snapshots(),
          builder: (context, snap) {
            final list = (snap.data?.docs ?? [])
                .map((d) => Booking.fromDoc(d))
                .toList()
              ..sort((a, b) => a.time.compareTo(b.time));
            final waiting = list.where((b) => b.status == stWaiting).length;
            final confirmed = list.where((b) => b.status == stConfirmed).length;
            final noShow = list.where((b) => b.status == stNoShow).length;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(cfg.name,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                    IconButton(
                      tooltip: 'قفل مواعيد',
                      icon: const Icon(Icons.event_busy),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => BlocksPage(config: cfg)),
                      ),
                    ),
                    IconButton(
                      tooltip: 'الإعدادات',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => showSettingsSheet(context, cfg),
                    ),
                    IconButton(
                      tooltip: 'خروج',
                      icon: const Icon(Icons.logout),
                      onPressed: () => FirebaseAuth.instance.signOut(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _stat('${list.length}', 'الكل', const Color(0xFF334155)),
                    _stat('$waiting', 'متوقع', const Color(0xFF6B7280)),
                    _stat('$confirmed', 'مؤكد', const Color(0xFF0F766E)),
                    _stat('$noShow', 'لم يحضر', const Color(0xFFB91C1C)),
                  ],
                ),
                const SizedBox(height: 16),
                if (list.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('مفيش حجوزات النهاردة')),
                    ),
                  ),
                ...list.map((b) => Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: Colors.grey.shade200),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: b.urgent
                                  ? const Color(0xFFFEF3C7)
                                  : const Color(0xFFCCFBF1),
                              child: Text(b.time.substring(0, 2),
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: b.urgent
                                          ? const Color(0xFF92400E)
                                          : const Color(0xFF0F766E))),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(b.time,
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w800)),
                                      const SizedBox(width: 8),
                                      Text(b.urgent ? 'مستعجل' : 'عادي',
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: b.urgent
                                                  ? const Color(0xFF92400E)
                                                  : const Color(0xFF0F766E))),
                                    ],
                                  ),
                                  Text('${b.name} · ${b.phone}',
                                      style: const TextStyle(fontSize: 13)),
                                  Text(b.status,
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: _statusColor(b.status))),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'تأكيد واتساب',
                              icon: const Icon(Icons.chat_bubble_outline),
                              color: const Color(0xFF0F766E),
                              onPressed: () => _sendWhatsApp(b, cfg),
                            ),
                            PopupMenuButton<String>(
                              icon: const Icon(Icons.more_vert),
                              onSelected: (v) async {
                                final ref = bookingsRef.doc(b.id);
                                if (v == 'del') {
                                  await ref.delete();
                                  await slotsRef
                                      .doc(slotKey(day, b.time))
                                      .delete()
                                      .catchError((_) {});
                                } else {
                                  await ref.update({'status': v});
                                }
                              },
                              itemBuilder: (c) => const [
                                PopupMenuItem(
                                    value: stConfirmed, child: Text('مؤكد')),
                                PopupMenuItem(
                                    value: stCame, child: Text('جاء')),
                                PopupMenuItem(
                                    value: stNoShow, child: Text('لم يحضر')),
                                PopupMenuItem(
                                    value: 'del', child: Text('مسح')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )),
              ],
            );
          },
        );
      },
    );
  }

  Widget _stat(String value, String label, Color color) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(
          children: [
            Text(value,
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800, color: color)),
            Text(label,
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}

Future<void> showSettingsSheet(BuildContext context, ClinicConfig current) async {
  var cfg = current;
  final nameCtrl = TextEditingController(text: cfg.name);
  final hours = List.generate(17, (i) => i + 7);
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (c) => StatefulBuilder(
      builder: (c, setSheet) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 20,
          bottom: MediaQuery.of(c).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('إعدادات العيادة',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 16),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                    labelText: 'اسم العيادة', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: cfg.startHour,
                decoration: const InputDecoration(
                    labelText: 'بداية اليوم', border: OutlineInputBorder()),
                items: hours
                    .map((h) => DropdownMenuItem(
                        value: h,
                        child: Text('${h.toString().padLeft(2, '0')}:00')))
                    .toList(),
                onChanged: (v) =>
                    setSheet(() => cfg = cfg.copyWith(startHour: v)),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: cfg.endHour,
                decoration: const InputDecoration(
                    labelText: 'نهاية اليوم', border: OutlineInputBorder()),
                items: hours
                    .map((h) => DropdownMenuItem(
                        value: h,
                        child: Text('${h.toString().padLeft(2, '0')}:00')))
                    .toList(),
                onChanged: (v) => setSheet(() => cfg = cfg.copyWith(endHour: v)),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: cfg.step,
                decoration: const InputDecoration(
                    labelText: 'مدة الكشف', border: OutlineInputBorder()),
                items: const [1, 2, 3, 4, 5, 10, 15, 20, 30, 45, 60]
                    .map((m) =>
                        DropdownMenuItem(value: m, child: Text('$m دقيقة')))
                    .toList(),
                onChanged: (v) => setSheet(() => cfg = cfg.copyWith(step: v)),
              ),
              const SizedBox(height: 14),
              const Text('أيام الإجازة',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: dayNames.entries.map((e) {
                  final on = cfg.offDays.contains(e.key);
                  return FilterChip(
                    label: Text(e.value, style: const TextStyle(fontSize: 12)),
                    selected: on,
                    onSelected: (v) => setSheet(() {
                      final list = [...cfg.offDays];
                      if (v) {
                        list.add(e.key);
                      } else {
                        list.remove(e.key);
                      }
                      cfg = cfg.copyWith(offDays: list);
                    }),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              Text('هيطلع ${cfg.slots.length} ميعاد في اليوم',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('حفظ'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (ok == true) {
    await clinicRef.update(cfg.copyWith(
      name: nameCtrl.text.trim().isEmpty ? cfg.name : nameCtrl.text.trim(),
    ).toMap());
  }
}

class BlocksPage extends StatelessWidget {
  final ClinicConfig config;
  const BlocksPage({super.key, required this.config});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('قفل مواعيد')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: clinicRef.snapshots(),
        builder: (context, snap) {
          final cfg =
              snap.hasData ? ClinicConfig.fromDoc(snap.data!) : config;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                  'دوس على الميعاد تقفله أو تفتحه. المقفول مش هيظهر للعملاء.',
                  style: TextStyle(color: Colors.grey)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: cfg.slots.map((t) {
                  final locked = cfg.blocked.contains(t);
                  return FilterChip(
                    label: Text(t,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(fontSize: 12)),
                    selected: locked,
                    selectedColor: const Color(0xFFFECACA),
                    onSelected: (_) async {
                      final list = [...cfg.blocked];
                      if (locked) {
                        list.remove(t);
                      } else {
                        list.add(t);
                      }
                      await clinicRef.update({'blocked': list});
                    },
                  );
                }).toList(),
              ),
            ],
          );
        },
      ),
    );
  }
}
