class TouringInvitation {
  const TouringInvitation(this.groupCode, [this.touringId]);
  final String groupCode;
  final String? touringId;
  String encode() => touringId == null
      ? groupCode
      : Uri(
          scheme: 'liverride',
          host: 'touring',
          pathSegments: [touringId!],
          queryParameters: {'kode': groupCode},
        ).toString();

  static TouringInvitation? parse(String value) {
    final text = value.trim();
    if (RegExp(r'^[a-zA-Z0-9]{6}$').hasMatch(text)) {
      return TouringInvitation(text.toUpperCase());
    }
    try {
      final uri = Uri.tryParse(text);
      if (uri == null ||
          uri.scheme != 'liverride' ||
          uri.host != 'touring' ||
          uri.pathSegments.length != 1) {
        return null;
      }
      final code = uri.queryParameters['kode']?.toUpperCase() ?? '';
      final id = uri.pathSegments.single;
      if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(code) ||
          !RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(id)) {
        return null;
      }
      return TouringInvitation(code, id);
    } on FormatException {
      return null;
    }
  }
}
