/// Perfil de la cuenta familiar, tal como lo guarda ATV+ para Android en el
/// documento `family`: `{id, name, color, avatar}`.
class Profile {
  const Profile({
    required this.id,
    required this.name,
    this.color = 0,
    this.avatar = 0,
  });

  final String id;
  final String name;

  /// Color ARGB guardado por la app de Android (0 = sin color elegido).
  final int color;

  /// Índice de avatar guardado por la app de Android.
  final int avatar;

  factory Profile.fromJson(Map<String, dynamic> json) {
    return Profile(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      color: json['color'] is num ? (json['color'] as num).toInt() : 0,
      avatar: json['avatar'] is num ? (json['avatar'] as num).toInt() : 0,
    );
  }
}

/// Resumen honesto de la última sincronización de lectura (Fase 1 solo lee;
/// subir cambios llega con las fases de contenido).
class SyncSummary {
  const SyncSummary({
    required this.documents,
    required this.decrypted,
    required this.failed,
    required this.sources,
    required this.addons,
    required this.at,
  });

  /// Documentos en el índice del servidor.
  final int documents;

  /// Documentos que se pudieron descargar y descifrar.
  final int decrypted;

  /// Documentos que fallaron al descargar o descifrar.
  final int failed;

  /// Listas IPTV detectadas en la configuración familiar (sin mostrarlas).
  final int sources;

  /// Addons detectados en la configuración familiar (sin mostrarlos).
  final int addons;

  final DateTime at;
}
