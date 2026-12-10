import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';

final FlutterLocalNotificationsPlugin notificationsPlugin =
    FlutterLocalNotificationsPlugin();

final StreamController<NotificationResponse> _notificationActionController =
    StreamController<NotificationResponse>.broadcast();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidSettings);

  await notificationsPlugin.initialize(
    initSettings,
    onDidReceiveNotificationResponse: (NotificationResponse response) {
      _notificationActionController.add(response);
    },
  );

  runApp(const MoodGeminiApp());
}

class MoodGeminiApp extends StatelessWidget {
  const MoodGeminiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mood & Routine Gemini',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const HomeController(),
    );
  }
}

class HomeController extends StatefulWidget {
  const HomeController({super.key});

  @override
  State<HomeController> createState() => _HomeControllerState();
}

class _HomeControllerState extends State<HomeController> {
  final TextEditingController _apiKeyController = TextEditingController();
  String _apiKey = '';
  String _tasteProfile = '';
  bool _onboardingDone = false;
  String _currentMoodAnswer = 'هادئ وأحتاج مكاناً مريحاً';
  String _suggestionResult = '';
  bool _loading = false;
  StreamSubscription<NotificationResponse>? _notifSub;

  final List> _fiveQuestions = [
    {'stage': 'في المكان (1/2)', 'q': 'هل الأجواء والإضاءة في المكان مريحة لمزاجك الآن؟'},
    {'stage': 'في المكان (2/2)', 'q': 'هل تشعر بالانسجام والهدوء بعد جلوسك في المكان؟'},
    {'stage': 'بعد المغادرة (3/5)', 'q': 'هل خرجت من المكان بشعور أفضل مما دخلت به؟'},
    {'stage': 'بعد 4 ساعات (4/5)', 'q': 'هل ما زال أثر هذه الزيارة إيجابياً على مزاجك بعد 4 ساعات؟'},
    {'stage': 'بعد 4 ساعات (5/5)', 'q': 'هل يناسب هذا النوع من الأماكن روتينك اليومي المعتاد؟'},
  ];

  final Map<int, String> _answers = {};

  @override
  void initState() {
    super.initState();
    _loadSavedData();
    _listenToNotificationActions();
  }

  void _listenToNotificationActions() {
    _notifSub = _notificationActionController.stream.listen((response) {
      final notifId = response.id;
      if (notifId == null || notifId < 1 || notifId > _fiveQuestions.length) {
        return;
      }
      final questionIndex = notifId - 1;
      if (response.actionId == 'yes_action') {
        setState(() {
          _answers[questionIndex] = 'نعم';
        });
      } else if (response.actionId == 'no_action') {
        setState(() {
          _answers[questionIndex] = 'لا';
        });
      }
    });
  }

  @override
  void dispose() {
    _notifSub?.cancel();
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _apiKey = prefs.getString('gemini_api_key') ?? '';
      _apiKeyController.text = _apiKey;
      _tasteProfile = prefs.getString('taste_profile') ?? '';
      _onboardingDone = prefs.getBool('onboarding_done') ?? false;
    });
  }

  Future<void> _saveApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_api_key', _apiKeyController.text.trim());
    setState(() {
      _apiKey = _apiKeyController.text.trim();
    });
  }

  Future<void> _completeOnboarding(List<String> responses) async {
    final prefs = await SharedPreferences.getInstance();
    final profile = 'ملف الذوق والمزاج الأولي: ${responses.join(" | ")}';
    await prefs.setString('taste_profile', profile);
    await prefs.setBool('onboarding_done', true);
    setState(() {
      _tasteProfile = profile;
      _onboardingDone = true;
    });
  }

  Future<bool> _ensureNotificationPermission() async {
    final status = await Permission.notification.status;
    if (status.isGranted) return true;
    final requested = await Permission.notification.request();
    return requested.isGranted;
  }

  Future<void> _showYesNoNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    final granted = await _ensureNotificationPermission();
    if (!granted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى السماح بإذن الإشعارات لتفعيل التنبيهات')),
      );
      return;
    }

    const androidDetails = AndroidNotificationDetails(
      'mood_channel',
      'Mood & Place Notifications',
      channelDescription: 'Interactive Yes/No notifications for mood and places',
      importance: Importance.max,
      priority: Priority.high,
      actions: <AndroidNotificationAction>[
        AndroidNotificationAction('yes_action', 'نعم', showsUserInterface: true),
        AndroidNotificationAction('no_action', 'لا', showsUserInterface: true),
      ],
    );
    const details = NotificationDetails(android: androidDetails);
    await notificationsPlugin.show(id, title, body, details);
  }

  Future<void> _askGeminiForSuggestion() async {
    if (_apiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل مفتاح Gemini API أولاً')),
      );
      return;
    }

    setState(() => _loading = true);
    try {
      final model = GenerativeModel(model: 'gemini-2.5-flash', apiKey: _apiKey);
      final prompt = '''
أنت مساعد ذكي لتحليل المزاج والروتين اليومي واقتراح الأماكن.
$_tasteProfile
حالة المستخدم الحالية: $_currentMoodAnswer
إجابات الأسئلة الخمسة (نعم/لا): $_answers

المطلوب باللغة العربية وباختصار واضح:
1. حلل مزاج المستخدم الحالي.
2. اقترح مكاناً مناسباً له الآن (مقهى هادئ، مساحة عمل، ممشى، مكان مفتوح، إلخ).
3. استنتج أنواع الأماكن المشابهة لمزاجه وجوه وروتينه اليومي.
''';
      final response = await model.generateContent([Content.text(prompt)]);
      setState(() {
        _suggestionResult = response.text ?? 'لم يتم استلام رد.';
      });

      await _showYesNoNotification(
        id: 100,
        title: 'تأكيد الوصول',
        body: 'هل وصلت إلى المكان المقترح الآن؟',
      );
    } catch (e) {
      setState(() {
        _suggestionResult = 'حدث خطأ أثناء الاتصال بـ Gemini: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_onboardingDone) {
      return _OnboardingScreen(onFinish: _completeOnboarding);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('تطبيق المزاج والروتين - Gemini')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _apiKeyController,
            decoration: InputDecoration(
              labelText: 'Gemini API Key',
              suffixIcon: IconButton(
                icon: const Icon(Icons.save),
                onPressed: _saveApiKey,
              ),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (_tasteProfile.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_tasteProfile),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            decoration: const InputDecoration(
              labelText: 'كيف تشعر أو ما هو مزاجك الآن؟',
              border: OutlineInputBorder(),
            ),
            onChanged: (val) => _currentMoodAnswer = val,
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _loading ? null : _askGeminiForSuggestion,
            icon: const Icon(Icons.auto_awesome),
            label: Text(
              _loading
                  ? 'جاري التحليل...'
                  : 'تحليل المزاج واقتراح مكان + إشعار الوصول',
            ),
          ),
          const SizedBox(height: 16),
          if (_suggestionResult.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(_suggestionResult),
              ),
            ),
          const SizedBox(height: 20),
          const Text(
            'الأسئلة الخمسة عبر الإشعارات (نعم / لا فقط):',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          ...List.generate(_fiveQuestions.length, (index) {
            final item = _fiveQuestions[index];
            final currentVal = _answers[index] ?? 'لم يُجب';
            return Card(
              child: ListTile(
                title: Text('${item['stage']}: ${item['q']}'),
                subtitle: Text('الإجابة المسجلة: $currentVal'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () {
                        setState(() => _answers[index] = 'نعم');
                        _showYesNoNotification(
                          id: index + 1,
                          title: item['stage']!,
                          body: '${item['q']} (تم تسجيل: نعم)',
                        );
                      },
                      child: const Text('نعم'),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() => _answers[index] = 'لا');
                        _showYesNoNotification(
                          id: index + 1,
                          title: item['stage']!,
                          body: '${item['q']} (تم تسجيل: لا)',
                        );
                      },
                      child: const Text('لا'),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _OnboardingScreen extends StatefulWidget {
  final Future<void> Function(List<String>) onFinish;
  const _OnboardingScreen({required this.onFinish});

  @override
  State<_OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<_OnboardingScreen> {
  final List<String> _questions = [
    'ما هو وقت اليوم الذي يكون فيه نشاطك وصفاء ذهنك في أعلى مستوى؟ (صباحاً / عصراً / ليلاً)',
    'عندما تريد تعديل مزاجك، تميل أكثر إلى الهدوء والعزلة أم إلى الحركة والاختلاط؟',
    'ما نوع الأجواء التي تريحك أكثر في المكان؟ (إضاءة خافتة، هواء مفتوح، مساحة منظمة)',
    'كيف يبدو روتينك اليومي المعتاد؟ (عمل/دراسة، تنقل مستمر، فترات راحة متقطعة)',
  ];
  final List<TextEditingController> _controllers =
      List.generate(4, (_) => TextEditingController());

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الاستبيان الأولي للتعرف على ذوقك')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'أجب عن هذه الأسئلة الخفيفة مرة واحدة ليتعرف التطبيق على طابعك المزاجي وروتينك اليومي:',
          ),
          const SizedBox(height: 16),
          ...List.generate(_questions.length, (i) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextField(
                controller: _controllers[i],
                decoration: InputDecoration(
                  labelText: _questions[i],
                  border: const OutlineInputBorder(),
                ),
              ),
            );
          }),
          ElevatedButton(
            onPressed: () {
              final answers = _controllers
                  .map((c) => c.text.trim().isEmpty ? 'غير محدد' : c.text.trim())
                  .toList();
              widget.onFinish(answers);
            },
            child: const Text('حفظ الذوق والبدء'),
          ),
        ],
      ),
    );
  }
}
