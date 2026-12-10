import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';

final FlutterLocalNotificationsPlugin notificationsPlugin = FlutterLocalNotificationsPlugin();

// ValueNotifier لإدارة حالة الإجابات القادمة من الإشعارات بشكل آمن ومنفصل عن الـ State
final ValueNotifier<Map<int, String>> answersNotifier = ValueNotifier({});

void _handleNotificationResponse(NotificationResponse response) {
  final actionId = response.actionId;
  final notificationId = response.id;

  if (actionId != null && notificationId != null) {
    final answer = actionId == 'yes_action' ? 'نعم' : 'لا';
    answersNotifier.value = {
      ...answersNotifier.value,
      notificationId: answer,
    };
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidSettings);

  await notificationsPlugin.initialize(
    initSettings,
    onDidReceiveNotificationResponse: _handleNotificationResponse,
    onDidReceiveBackgroundNotificationResponse: _handleNotificationResponse,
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

  // تم تصحيح نوع القائمة من List> إلى List>
  final List<Map<String, String>> _fiveQuestions = [
    {'stage': 'في المكان (1/2)', 'q': 'هل الأجواء والإضاءة في المكان مريحة لمزاجك الآن؟'},
    {'stage': 'في المكان (2/2)', 'q': 'هل تشعر بالانسجام والهدوء بعد جلوسك في المكان؟'},
    {'stage': 'بعد المغادرة (3/5)', 'q': 'هل خرجت من المكان بشعور أفضل مما دخلت به؟'},
    {'stage': 'بعد 4 ساعات (4/5)', 'q': 'هل ما زال أثر هذه الزيارة إيجابياً على مزاجك بعد 4 ساعات؟'},
    {'stage': 'بعد 4 ساعات (5/5)', 'q': 'هل يناسب هذا النوع من الأماكن روتينك اليومي المعتاد؟'},
  ];

  Map<int, String> _answers = {};

  @override
  void initState() {
    super.initState();
    _loadSavedData();
    // الاستماع للتغييرات القادمة من الإشعارات وتحديث الواجهة بأمان
    answersNotifier.addListener(_onAnswersChanged);
  }

  void _onAnswersChanged() {
    setState(() {
      _answers.clear();
      for (int i = 0; i < _fiveQuestions.length; i++) {
        int notifId = i + 1;
        if (answersNotifier.value.containsKey(notifId)) {
          _answers[i] = answersNotifier.value[notifId]!;
        }
      }
    });
  }

  @override
  void dispose() {
    answersNotifier.removeListener(_onAnswersChanged);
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

  Future<void> _showYesNoNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    // طلب إذن الإشعارات ديناميكياً (مطلوب لأندرويد 13+)
    var status = await Permission.notification.status;
    if (status.isDenied || status.isPermanentlyDenied) {
      status = await Permission.notification.request();
    }

    if (!status.isGranted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى السماح بإرسال الإشعارات من إعدادات التطبيق')),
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
      // ملاحظة: تم استخدام gemini-1.5-flash للاستقرار.
      // إذا كان لديك وصول لنموذج تجريبي باسم gemini-2.5-flash، يمكنك تغييره هنا.
      final model = GenerativeModel(model: 'gemini-1.5-flash', apiKey: _apiKey);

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
      setState(() => _loading = false);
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
            label: Text(_loading ? 'جاري التحليل...' : 'تحليل المزاج واقتراح مكان + إشعار الوصول'),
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
          const SizedBox(height: 24),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'فريق التطوير: MB8K • Ali Sufyan • SD',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                  SizedBox(height: 6),
                  Text('التواصل: alisufain93@gmail.com'),
                ],
              ),
            ),
          ),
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
