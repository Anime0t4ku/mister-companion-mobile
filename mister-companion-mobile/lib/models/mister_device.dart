class MiSTerDevice {
  final String name;
  final String ip;
  final String username;
  final String password;

  const MiSTerDevice({
    required this.name,
    required this.ip,
    required this.username,
    required this.password,
  });

  MiSTerDevice copyWith({
    String? name,
    String? ip,
    String? username,
    String? password,
  }) {
    return MiSTerDevice(
      name: name ?? this.name,
      ip: ip ?? this.ip,
      username: username ?? this.username,
      password: password ?? this.password,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'ip': ip,
      'username': username,
      'password': password,
    };
  }

  factory MiSTerDevice.fromJson(Map<String, dynamic> json) {
    return MiSTerDevice(
      name: json['name'] as String? ?? '',
      ip: json['ip'] as String? ?? '',
      username: json['username'] as String? ?? 'root',
      password: json['password'] as String? ?? '1',
    );
  }
}