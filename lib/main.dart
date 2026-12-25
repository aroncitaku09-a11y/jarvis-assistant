import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const JarvisApp());

class JarvisApp extends StatelessWidget {
  const JarvisApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jarvis',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF00C8FF),
        scaffoldBackgroundColor: const Color(0xFF07101B),
        cardTheme: const CardTheme(
          color: Color(0xFF111C2D),
          elevation: 0,
          margin: EdgeInsets.zero,
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFF0A1422),
          indicatorColor: Color(0x253BC9FF),
        ),
      ),
      home: const JarvisHome(),
    );
  }
}

class JarvisHome extends StatefulWidget {
  const JarvisHome({super.key});

  @override
  State<JarvisHome> createState() => _JarvisHomeState();
}

class _JarvisHomeState extends State<JarvisHome> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final SpeechToText _speech = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final List<_Message> _messages = [];
  final List<_Reminder> _reminders = [];
  bool _listening = false;
  bool _speechReady = false;
  bool _wakeWordEnabled = true;
  bool _wakeListening = false;
  int _selectedIndex = 0;
  TimeOfDay _morningTime = const TimeOfDay(hour: 7, minute: 30);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('jarvis_reminders') ?? [];
    final wakeWordEnabled = prefs.getBool('wake_word_enabled') ?? true;
    setState(() {
      _reminders
        ..clear()
        ..addAll(raw.map((item) => _Reminder.fromJson(jsonDecode(item))));
      final hour = prefs.getInt('morning_hour');
      final minute = prefs.getInt('morning_minute');
      if (hour != null && minute != null) {
        _morningTime = TimeOfDay(hour: hour, minute: minute);
      }
      _wakeWordEnabled = wakeWordEnabled;
    });
    await _tts.setSpeechRate(0.48);
    await _tts.setPitch(1.0);
    _speechReady = await _speech.initialize(
      onError: (_) => setState(() => _listening = false),
      onStatus: (status) {
        if (status == 'done' &&
            _wakeWordEnabled &&
            !_wakeListening &&
            !_listening &&
            mounted) {
          _startWakeListening();
        }
      },
    );
    if (_speechReady && _wakeWordEnabled) {
      await _startWakeListening();
    }
  }

  Future<void> _saveReminders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'jarvis_reminders',
      _reminders.map((item) => jsonEncode(item.toJson())).toList(),
    );
  }

  Future<void> _send(String text) async {
    final message = text.trim();
    if (message.isEmpty) return;
    _input.clear();
    setState(() => _messages.add(_Message(message, true)));
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final reply = await _handleCommand(message);
    if (!mounted) return;
    setState(() => _messages.add(_Message(reply, false)));
    await _tts.speak(reply);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<String> _handleCommand(String raw) async {
    final text = raw.toLowerCase().trim();
    if (text.contains('brief') || text.contains('morgen') || text.contains('status')) {
      final now = DateTime.now();
      final next = _reminders.where((r) => r.active).take(3).toList();
      final buffer = StringBuffer(
        'Guten Morgen. Es ist ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}. ',
      );
      if (next.isEmpty) {
        buffer.write('Du hast derzeit keine aktiven Erinnerungen.');
      } else {
        buffer.write('Deine nächsten Erinnerungen sind: ');
        buffer.write(next.map((r) => r.title).join(', '));
      }
      return buffer.toString();
    }
    if (text.startsWith('erinner') || text.contains('merk dir')) {
      final title = raw
          .replaceFirst(RegExp(r'(?i)erinnere mich|merk dir'), '')
          .replaceFirst(RegExp(r'(?i)an |daran '), '')
          .trim();
      if (title.isEmpty) return 'Was soll ich für dich merken?';
      setState(() => _reminders.add(_Reminder(title)));
      await _saveReminders();
      return 'Erinnerung gespeichert: $title';
    }
    if (text.contains('erinnerungen') || text.contains('aufgaben')) {
      if (_reminders.isEmpty) return 'Du hast noch keine Erinnerungen.';
      return 'Erinnerungen: ${_reminders.map((r) => r.title).join('; ')}';
    }
    if (text.contains('anruf') || text.contains('rufe') || text.contains('call')) {
      final number = RegExp(r'\+?[0-9][0-9 ()-]{5,}').firstMatch(raw)?.group(0);
      if (number == null) return 'Bitte nenne mir eine Telefonnummer.';
      return _confirmExternal(
        'Anruf',
        'Soll ich jetzt $number anrufen?',
        'tel:${number.replaceAll(RegExp(r'[ ()-]'), '')}',
      );
    }
    if (text.contains('sms') || text.contains('nachricht') || text.contains('message')) {
      final number = RegExp(r'\+?[0-9][0-9 ()-]{5,}').firstMatch(raw)?.group(0);
      if (number == null) return 'Bitte nenne mir eine Telefonnummer.';
      return _confirmExternal(
        'Nachricht',
        'Soll ich eine Nachricht an $number öffnen?',
        'sms:${number.replaceAll(RegExp(r'[ ()-]'), '')}',
      );
    }
    if (text.contains('karte') || text.contains('navigation') || text.contains('fahr zu')) {
      final query = raw
          .replaceFirst(RegExp(r'(?i)öffne karte|karte|navigation|fahr zu'), '')
          .trim();
      if (query.isEmpty) return 'Wohin soll ich dich führen?';
      final uri = Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': query});
      return _confirmExternal('Navigation', 'Soll ich die Karte für $query öffnen?', uri.toString());
    }
    if (text.contains('youtube')) {
      return _confirmExternal(
        'YouTube',
        'Soll ich YouTube öffnen?',
        'https://www.youtube.com',
      );
    }
    if (text.contains('hallo') || text.contains('hey') || text.contains('servus')) {
      return 'Hallo. Ich bin bereit. Du kannst mich um Erinnerungen, eine Morgenlektüre, Anrufe, Nachrichten oder Navigation bitten.';
    }
    if (text.contains('hilfe') || text == '?') {
      return 'Beispiele: „Morgenbriefing“, „Erinnerung Zahnarzt morgen“, „Rufe +49 123456789 an“, „Navigiere zum Bahnhof“ oder „Liste meine Aufgaben“.';
    }
    return 'Ich habe „$raw“ verstanden. Für komplexe Fragen benötige ich eine konfigurierbare KI-Verbindung; meine Offline-Befehle funktionieren bereits.';
  }

  String _confirmExternal(String title, String question, String uri) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(question),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);
              },
              child: const Text('Ausführen'),
            ),
          ],
        ),
      );
    });
    return '$question';
  }

  Future<void> _toggleListening() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }
    _wakeListening = false;
    if (!_speechReady) {
      await _load();
    }
    if (!_speechReady) {
      await _send('Spracheingabe ist auf diesem Gerät nicht verfügbar.');
      return;
    }
    setState(() => _listening = true);
    await _speech.listen(
      onResult: (result) {
        _input.text = result.recognizedWords;
        if (result.finalResult) {
          setState(() => _listening = false);
          _send(result.recognizedWords);
        }
      },
      listenMode: ListenMode.confirmation,
      localeId: 'de-DE',
    );
  }

  Future<void> _startWakeListening() async {
    if (!_speechReady ||
        !_wakeWordEnabled ||
        _wakeListening ||
        _listening ||
        kIsWeb) {
      return;
    }
    _wakeListening = true;
    await _speech.listen(
      onResult: (result) {
        final heard = result.recognizedWords.toLowerCase().trim();
        if (!heard.contains('hey jarvis') && !heard.startsWith('jarvis')) {
          return;
        }
        _wakeListening = false;
        _speech.stop();
        var command = heard
            .replaceFirst(RegExp(r'^hey\s+jarvis[\s,:-]*'), '')
            .replaceFirst(RegExp(r'^jarvis[\s,:-]*'), '')
            .trim();
        if (command.isEmpty) {
          command = 'Hallo';
        } else {
          command = command[0].toUpperCase() + command.substring(1);
        }
        _send(command);
      },
      listenMode: ListenMode.dictation,
      listenFor: const Duration(seconds: 8),
      pauseFor: const Duration(seconds: 3),
      localeId: 'de-DE',
    );
  }

  Future<void> _setWakeWord(bool enabled) async {
    setState(() => _wakeWordEnabled = enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('wake_word_enabled', enabled);
    if (enabled) {
      await _startWakeListening();
    } else {
      _wakeListening = false;
      await _speech.stop();
    }
  }

  Future<void> _editMorningTime() async {
    final selected = await showTimePicker(context: context, initialTime: _morningTime);
    if (selected == null) return;
    setState(() => _morningTime = selected);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('morning_hour', selected.hour);
    await prefs.setInt('morning_minute', selected.minute);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _chatPage(),
      _reminderPage(),
      _briefingPage(),
      _settingsPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.radar, color: Color(0xFF38CFFF), size: 22),
            SizedBox(width: 9),
            Text(
              'JARVIS',
              style: TextStyle(
                letterSpacing: 3,
                fontWeight: FontWeight.w700,
                fontSize: 17,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Sprachausgabe testen',
            onPressed: () => _tts.speak('Jarvis ist bereit.'),
            icon: const Icon(Icons.volume_up),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: pages[_selectedIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.notifications_none), label: 'Erinnerungen'),
          NavigationDestination(icon: Icon(Icons.wb_sunny_outlined), label: 'Morgen'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'Steuerung'),
        ],
      ),
      floatingActionButton: _selectedIndex == 0
          ? FloatingActionButton(
              onPressed: _toggleListening,
              backgroundColor: _listening ? Colors.redAccent : null,
              child: Icon(_listening ? Icons.stop : Icons.mic),
            )
          : null,
    );
  }

  Widget _chatPage() {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Guten Morgen'
        : hour < 18
            ? 'Guten Tag'
            : 'Guten Abend';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF07101B), Color(0xFF0A1727), Color(0xFF08111E)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 850;
          final content = <Widget>[
            Expanded(
              flex: wide ? 5 : 0,
              child: _dashboardOverview(greeting),
            ),
            if (wide) const SizedBox(width: 18),
            Expanded(
              flex: wide ? 7 : 0,
              child: _chatPanel(),
            ),
          ];
          return Padding(
            padding: EdgeInsets.fromLTRB(
              wide ? 28 : 14,
              8,
              wide ? 28 : 14,
              12,
            ),
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: content,
                  )
                : Column(
                    children: [
                      _dashboardOverview(greeting),
                      const SizedBox(height: 14),
                      Expanded(child: _chatPanel()),
                    ],
                  ),
          );
        },
      ),
    );
  }

  Widget _dashboardOverview(String greeting) {
    final activeReminders =
        _reminders.where((reminder) => reminder.active).length;
    return ListView(
      shrinkWrap: true,
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF12304B), Color(0xFF0C1D30)],
            ),
            border: Border.all(color: const Color(0x332FC4FF)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.radar, color: Color(0xFF4DD5FF), size: 32),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF183B32),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, color: Color(0xFF55DBA4), size: 8),
                        SizedBox(width: 7),
                        Text(
                          'SYSTEM ONLINE',
                          style: TextStyle(
                            color: Color(0xFF82EFC1),
                            fontSize: 10,
                            letterSpacing: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                greeting,
                style: const TextStyle(
                  color: Color(0xFF9CB1C6),
                  fontSize: 14,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                'Womit kann ich helfen?',
                style: TextStyle(
                  fontSize: 25,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _statusCard(
                Icons.notifications_active_outlined,
                'Erinnerungen',
                '$activeReminders aktiv',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _statusCard(
                Icons.wb_sunny_outlined,
                'Morgenmodus',
                _morningTime.format(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const Text(
          'SCHNELLACTIONS',
          style: TextStyle(
            color: Color(0xFF8292A5),
            fontSize: 11,
            letterSpacing: 1.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        _quickAction(
          Icons.wb_sunny_outlined,
          'Morgenbriefing',
          'Aktuellen Status vorlesen',
          'Morgenbriefing',
        ),
        const SizedBox(height: 8),
        _quickAction(
          Icons.add_alarm_outlined,
          'Erinnerung',
          'Neue Aufgabe speichern',
          null,
          onTap: _addReminder,
        ),
        const SizedBox(height: 8),
        _quickAction(
          Icons.navigation_outlined,
          'Navigation',
          'Ein Ziel öffnen',
          'Navigiere zum nächsten Bahnhof',
        ),
      ],
    );
  }

  Widget _statusCard(IconData icon, String title, String value) {
    return Container(
      height: 100,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF101C2B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0x1AFFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF67D0F7), size: 20),
          const Spacer(),
          Text(
            title,
            style: const TextStyle(color: Color(0xFF92A4B7), fontSize: 11),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _quickAction(
    IconData icon,
    String title,
    String subtitle,
    String? command, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: const Color(0xFF101C2B),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap ?? () => _send(command ?? ''),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0x1AFFFFFF)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0x1A45C4FF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: const Color(0xFF67D0F7), size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Color(0xFF8292A5),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right,
                  color: Color(0xFF66798C), size: 19),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chatPanel() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xE50D1826),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0x22FFFFFF)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x221BC9FF),
                  ),
                  child: const Icon(
                    Icons.radar,
                    color: Color(0xFF63D7FF),
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Jarvis',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      'Persönlicher Assistent',
                      style: TextStyle(
                        color: Color(0xFF8292A5),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF55DBA4),
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0x12FFFFFF)),
          Expanded(
            child: _messages.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.graphic_eq,
                          size: 54,
                          color: Color(0xFF3AADD4),
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Bereit für deinen nächsten Auftrag',
                          style: TextStyle(
                            color: Color(0xFF9FB0C1),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(14),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final message = _messages[index];
                      return Align(
                        alignment: message.user
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 620),
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: message.user
                                ? const Color(0xFF147CA5)
                                : const Color(0xFF17283A),
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(16),
                              topRight: const Radius.circular(16),
                              bottomLeft: Radius.circular(
                                message.user ? 16 : 4,
                              ),
                              bottomRight: Radius.circular(
                                message.user ? 4 : 16,
                              ),
                            ),
                          ),
                          child: Text(message.text),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    textInputAction: TextInputAction.send,
                    onSubmitted: _send,
                    decoration: InputDecoration(
                      hintText: 'Nachricht oder Befehl...',
                      hintStyle: const TextStyle(color: Color(0xFF71849A)),
                      filled: true,
                      fillColor: const Color(0xFF101C2B),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0xFF31AFE0),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: IconButton(
                    onPressed: () => _send(_input.text),
                    icon: const Icon(Icons.arrow_upward, size: 21),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _reminderPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          onPressed: _addReminder,
          icon: const Icon(Icons.add),
          label: const Text('Erinnerung hinzufügen'),
        ),
        const SizedBox(height: 12),
        if (_reminders.isEmpty)
          const Card(child: ListTile(title: Text('Keine Erinnerungen')))
        else
          ..._reminders.map(
            (reminder) => Card(
              child: SwitchListTile(
                title: Text(reminder.title),
                subtitle: Text(reminder.created),
                value: reminder.active,
                onChanged: (value) {
                  setState(() => reminder.active = value);
                  _saveReminders();
                },
                secondary: IconButton(
                  tooltip: 'Löschen',
                  onPressed: () {
                    setState(() => _reminders.remove(reminder));
                    _saveReminders();
                  },
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _addReminder() async {
    final controller = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Neue Erinnerung'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Zum Beispiel Zahnarzt um 10 Uhr'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Speichern'),
          ),
        ],
      ),
    );
    if (result != true || controller.text.trim().isEmpty) return;
    setState(() => _reminders.add(_Reminder(controller.text.trim())));
    await _saveReminders();
  }

  Widget _briefingPage() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Card(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Morgenbriefing', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text('Liest Uhrzeit und Erinnerungen vor und kann auch per Sprachbefehl gestartet werden.'),
              ],
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Tägliche Vorlesezeit'),
            subtitle: Text(_morningTime.format(context)),
            trailing: const Icon(Icons.edit),
            onTap: _editMorningTime,
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _send('Morgenbriefing'),
          icon: const Icon(Icons.play_arrow),
          label: const Text('Jetzt vorlesen'),
        ),
      ],
    );
  }

  Widget _settingsPage() {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: SwitchListTile(
            secondary: const Icon(Icons.record_voice_over),
            title: const Text('Hey Jarvis aktivieren'),
            subtitle: const Text(
              'Erkennt „Hey Jarvis“ und öffnet den Sprachbefehl.',
            ),
            value: _wakeWordEnabled,
            onChanged: kIsWeb ? null : _setWakeWord,
          ),
        ),
        const Card(
          child: ListTile(
            leading: Icon(Icons.security),
            title: Text('Lokale Daten'),
            subtitle: Text('Erinnerungen werden nur auf diesem Gerät gespeichert.'),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.phone),
            title: const Text('Anrufe'),
            subtitle: Text(isDesktop
                ? 'Öffnet die Standard-Telefonanwendung.'
                : 'Öffnet die Telefon-App nur nach Bestätigung.'),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.wifi_off),
            title: const Text('Offline-Modus'),
            subtitle: const Text('Einige Befehle und Erinnerungen funktionieren ohne Internet.'),
          ),
        ),
      ],
    );
  }
}

class _Message {
  _Message(this.text, this.user);
  final String text;
  final bool user;
}

class _Reminder {
  _Reminder(this.title, {this.active = true, String? created})
      : created = created ?? DateTime.now().toIso8601String();

  final String title;
  bool active;
  final String created;

  factory _Reminder.fromJson(dynamic json) => _Reminder(
        json['title'] as String,
        active: json['active'] as bool? ?? true,
        created: json['created'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'active': active,
        'created': created,
      };
}
