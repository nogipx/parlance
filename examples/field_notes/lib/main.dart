import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Action;
import 'package:flutter_bloc/flutter_bloc.dart';

import 'notes_bloc.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = await Session.open();
  runApp(FieldNotes(session: session));
}

class FieldNotes extends StatefulWidget {
  const FieldNotes({super.key, required this.session});
  final Session session;

  @override
  State<FieldNotes> createState() => _FieldNotesState();
}

class _FieldNotesState extends State<FieldNotes> {
  late final bloc = NotesBloc(widget.session.notes, widget.session.pins);

  @override
  void dispose() {
    final session = widget.session;
    unawaited(bloc.close().then((_) => session.close()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: bloc,
    child: MaterialApp(
      title: 'Field Notes',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xff709eff),
        scaffoldBackgroundColor: const Color(0xff10141c),
      ),
      home: NotebookScreen(
        autoPin: widget.session.autoPin,
        setAutoPin: (value) => setState(() => widget.session.autoPin = value),
      ),
    ),
  );
}

class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    required this.autoPin,
    required this.setAutoPin,
    super.key,
  });
  final bool autoPin;
  final ValueChanged<bool> setAutoPin;
  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> {
  final draft = TextEditingController();
  String filter = '';

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<NotesBloc>();
    void save() => bloc.add(Save(draft.text));
    return Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: BlocConsumer<NotesBloc, Screen>(
              listenWhen: (previous, next) => previous.saving && !next.saving,
              listener: (_, state) {
                if (state.error == null) draft.clear();
              },
              builder: (context, state) {
                final visible = state.notes.reversed.where(
                  (note) => note.text.toLowerCase().contains(filter),
                );
                return ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 32,
                  ),
                  children: [
                    Text(
                      'Field Notes',
                      style: Theme.of(context).textTheme.headlineLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    const Text('Notes last until you reload.'),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-pin new notes'),
                      value: widget.autoPin,
                      onChanged: widget.setAutoPin,
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: draft,
                      enabled: !state.saving,
                      maxLength: 200,
                      onSubmitted: (_) => save(),
                      decoration: const InputDecoration(
                        labelText: 'New note',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        FilledButton(
                          onPressed: state.saving ? null : save,
                          child: const Text('Add note'),
                        ),
                        TextButton(
                          onPressed: state.canClear
                              ? () => bloc.add(ClearPin())
                              : null,
                          child: const Text('Clear pin'),
                        ),
                      ],
                    ),
                    if (state.error != null)
                      Text(
                        state.error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 24),
                    if (state.notes.isEmpty)
                      const Text('Add your first observation.')
                    else ...[
                      TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Filter notes',
                        ),
                        onChanged: (value) =>
                            setState(() => filter = value.trim().toLowerCase()),
                      ),
                      if (visible.isEmpty) const Text('No matching notes.'),
                      for (final note in visible)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(note.text),
                          subtitle: note.id == state.latest
                              ? const Text('Latest')
                              : null,
                          trailing: note.id == state.pinned
                              ? const Icon(
                                  Icons.push_pin,
                                  color: Color(0xffffc65c),
                                  semanticLabel: 'Pinned',
                                )
                              : IconButton(
                                  tooltip: 'Pin note',
                                  icon: const Icon(Icons.push_pin_outlined),
                                  onPressed: () => bloc.add(Pin(note.id)),
                                ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
