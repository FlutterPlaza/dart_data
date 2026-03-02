import 'package:flutter/material.dart';
import 'package:dart_data/dart_data.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

// ---------------------------------------------------------------------------
// Model & Schema
// ---------------------------------------------------------------------------

class Todo {
  final String id;
  final String title;
  final bool completed;

  Todo({required this.id, required this.title, this.completed = false});

  Todo copyWith({String? id, String? title, bool? completed}) => Todo(
    id: id ?? this.id,
    title: title ?? this.title,
    completed: completed ?? this.completed,
  );
}

class TodoSchema extends ModelSchema<Todo> {
  @override
  String get modelName => 'Todo';

  @override
  String get tableName => 'todos';

  @override
  List<ColumnDefinition> get columns => const [
    ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    ColumnDefinition(
      name: 'title',
      dartName: 'title',
      sqliteType: SqliteType.text,
    ),
    ColumnDefinition(
      name: 'completed',
      dartName: 'completed',
      sqliteType: SqliteType.integer,
    ),
  ];

  @override
  List<IndexDefinition> get indexes => const [];

  @override
  Todo fromJson(Map<String, dynamic> json) => Todo(
    id: json['id'] as String,
    title: json['title'] as String,
    completed: (json['completed'] as int) != 0,
  );

  @override
  Map<String, dynamic> toJson(Todo model) => {
    'id': model.id,
    'title': model.title,
    'completed': model.completed ? 1 : 0,
  };

  @override
  String getId(Todo model) => model.id;
}

// ---------------------------------------------------------------------------
// App
// ---------------------------------------------------------------------------

void main() {
  runApp(const TodoApp());
}

class TodoApp extends StatelessWidget {
  const TodoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Data Todos',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: const TodoListScreen(),
    );
  }
}

// ---------------------------------------------------------------------------
// Todo List Screen
// ---------------------------------------------------------------------------

class TodoListScreen extends StatefulWidget {
  const TodoListScreen({super.key});

  @override
  State<TodoListScreen> createState() => _TodoListScreenState();
}

class _TodoListScreenState extends State<TodoListScreen> {
  DartData? _fd;
  Repository<Todo>? _repo;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initDartData();
  }

  Future<void> _initDartData() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final dbPath = p.join(dir.path, 'dart_data_example.db');

      final fd = await DartData.initialize(
        databasePath: dbPath,
        schemas: [TodoSchema()],
      );

      setState(() {
        _fd = fd;
        _repo = fd.repository<Todo>(TodoSchema());
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _fd?.dispose();
    DartData.resetForTesting();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Flutter Data Todos')),
        body: Center(child: Text('Error: $_error')),
      );
    }

    if (_repo == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Flutter Data Todos')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Flutter Data Todos'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_sweep),
            tooltip: 'Clear completed',
            onPressed: _clearCompleted,
          ),
        ],
      ),
      body: StreamBuilder<List<Todo>>(
        stream: _repo!.watchAll(
          orderBy: OrderBy('_created_at', descending: true),
        ),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final todos = snapshot.data!;

          if (todos.isEmpty) {
            return const Center(
              child: Text(
                'No todos yet.\nTap + to add one.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, color: Colors.grey),
              ),
            );
          }

          return ListView.builder(
            itemCount: todos.length,
            itemBuilder: (context, index) {
              final todo = todos[index];
              return _TodoTile(
                todo: todo,
                onToggle: () => _toggleTodo(todo),
                onDelete: () => _deleteTodo(todo),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addTodo,
        tooltip: 'Add Todo',
        child: const Icon(Icons.add),
      ),
    );
  }

  Future<void> _addTodo() async {
    final title = await showDialog<String>(
      context: context,
      builder: (context) => const _AddTodoDialog(),
    );
    if (title != null && title.isNotEmpty) {
      await _repo!.save(Todo(id: '', title: title));
    }
  }

  Future<void> _toggleTodo(Todo todo) async {
    await _repo!.save(todo.copyWith(completed: !todo.completed));
  }

  Future<void> _deleteTodo(Todo todo) async {
    await _repo!.delete(todo, hard: true);
  }

  Future<void> _clearCompleted() async {
    final todos = await _repo!.findAll(
      where: QueryBuilder().where('completed', equals: 1),
    );
    for (final todo in todos) {
      await _repo!.delete(todo, hard: true);
    }
  }
}

// ---------------------------------------------------------------------------
// Todo Tile
// ---------------------------------------------------------------------------

class _TodoTile extends StatelessWidget {
  final Todo todo;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  const _TodoTile({
    required this.todo,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: ValueKey(todo.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red,
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      child: ListTile(
        leading: Checkbox(value: todo.completed, onChanged: (_) => onToggle()),
        title: Text(
          todo.title,
          style: TextStyle(
            decoration: todo.completed ? TextDecoration.lineThrough : null,
            color: todo.completed ? Colors.grey : null,
          ),
        ),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline),
          onPressed: onDelete,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Add Todo Dialog
// ---------------------------------------------------------------------------

class _AddTodoDialog extends StatefulWidget {
  const _AddTodoDialog();

  @override
  State<_AddTodoDialog> createState() => _AddTodoDialogState();
}

class _AddTodoDialogState extends State<_AddTodoDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New Todo'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'What needs to be done?'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }

  void _submit() {
    Navigator.pop(context, _controller.text.trim());
  }
}
