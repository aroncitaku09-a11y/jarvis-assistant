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
        scaffoldBackgroundColor: const Color(0xFF07111F),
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
    setState(() {
      _reminders
        ..clear()
        ..addAll(raw.map((item) => _Reminder.fromJson(jsonDecode(item))));
      final hour = prefs.getInt('morning_hour');
      final minute = prefs.getInt('morning_minute');
      if (hour != null && minute != null) {
        _morningTime = TimeOfDay(hour: hour, minute: minute);
      }
    });
    await _tts.setSpeechRate(0.48);
    await _tts.setPitch(1.0);
    _speechReady = await _speech.initialize(
      onError: (_) => setState(() => _listening = false),
      onStatus: (_) {},
    );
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
        title: const Text('JARVIS'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Sprachausgabe testen',
            onPressed: () => _tts.speak('Jarvis ist bereit.'),
            icon: const Icon(Icons.volume_up),
          ),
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
    return Column(
      children: [
        Expanded(
          child: _messages.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.radar, size: 72, color: Color(0xFF00C8FF)),
                      SizedBox(height: 16),
                      Text('Bereit.', style: TextStyle(fontSize: 24)),
                      SizedBox(height: 8),
                      Text('Tippe oder sprich einen Befehl'),
                    ],
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) {
                    final message = _messages[index];
                    return Align(
                      alignment: message.user ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 620),
                        margin: const EdgeInsets.symmetric(vertical: 5),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                        decoration: BoxDecoration(
                          color: message.user
                              ? const Color(0xFF0A89B9)
                              : const Color(0xFF15263A),
                          borderRadius: BorderRadius.circular(16),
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
                  decoration: const InputDecoration(
                    hintText: 'Nachricht oder Befehl...',
                    filled: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: () => _send(_input.text),
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ],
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
