import 'package:dart_data/dart_data.dart';

class User {
  final String id;
  final String name;
  final String email;
  final int age;

  User({
    required this.id,
    required this.name,
    required this.email,
    this.age = 0,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is User &&
          id == other.id &&
          name == other.name &&
          email == other.email;

  @override
  int get hashCode => Object.hash(id, name, email);
}

class UserSchema extends ModelSchema<User> {
  @override
  String get modelName => 'User';

  @override
  String get tableName => 'users';

  @override
  List<ColumnDefinition> get columns => const [
    ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    ColumnDefinition(
      name: 'name',
      dartName: 'name',
      sqliteType: SqliteType.text,
    ),
    ColumnDefinition(
      name: 'email',
      dartName: 'email',
      sqliteType: SqliteType.text,
      isIndexed: true,
    ),
    ColumnDefinition(
      name: 'age',
      dartName: 'age',
      sqliteType: SqliteType.integer,
    ),
  ];

  @override
  List<IndexDefinition> get indexes => const [
    IndexDefinition(name: 'idx_users_email', columns: ['email'], unique: true),
  ];

  @override
  User fromJson(Map<String, dynamic> json) => User(
    id: json['id'] as String,
    name: json['name'] as String,
    email: json['email'] as String,
    age: json['age'] as int? ?? 0,
  );

  @override
  Map<String, dynamic> toJson(User model) => {
    'id': model.id,
    'name': model.name,
    'email': model.email,
    'age': model.age,
  };

  @override
  String getId(User model) => model.id;
}
