import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A client-generated row id (UUID v4).
String newId() => _uuid.v4();
