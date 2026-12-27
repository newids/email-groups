import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'ai_provider.dart';
import 'claude_provider.dart' show serverMessage;

/// Ollama가 쓰는 기본 포트.
const defaultLocalPort = 11434;

bool _isTailscaleName(String host) => host.endsWith('.ts.net');

/// Tailscale이 기기에 나눠 주는 주소인지. (100.64.0.0/10, fd7a:115c:a1e0::/48)
bool isTailscaleHost(String host) {
  if (_isTailscaleName(host.toLowerCase())) return true;
  final bytes = InternetAddress.tryParse(host)?.rawAddress;
  if (bytes == null) return false;
  if (bytes.length == 4) return bytes[0] == 100 && (bytes[1] & 0xc0) == 64;
  const prefix = [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0];
  return [for (var i = 0; i < 6; i++) bytes[i] == prefix[i]].every((m) => m);
}

/// 이 기기, 같은 공유기 안, Tailscale 안의 주소인지.
/// 이런 주소만 암호화하지 않은 http 연결을 허용한다.
bool isPrivateHost(String host) {
  final name = host.toLowerCase();
  if (isTailscaleHost(name)) return true;
  final address = InternetAddress.tryParse(name);
  if (address == null) {
    // 점이 없는 이름은 공유기나 Tailscale(MagicDNS)이 정해 준 기기 이름이다.
    return !name.contains('.') || name.endsWith('.local');
  }
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  if (bytes.length == 16) return (bytes[0] & 0xfe) == 0xfc;
  return bytes[0] == 10 ||
      (bytes[0] == 172 && (bytes[1] & 0xf0) == 16) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

/// 사용자가 적은 서버 주소를 다듬는다. `my-mac`, `100.64.0.1:11434`,
/// `https://my-mac.example.ts.net` 같은 형식을 받는다.
/// 쓸 수 없는 주소면 [FormatException]을 던진다.
Uri parseLocalAddress(String input) {
  final text = input.trim();
  if (text.isEmpty) throw const FormatException('서버 주소를 입력하세요.');
  const invalid = FormatException('서버 주소 형식이 올바르지 않습니다.');
  final hasScheme = text.contains('://');
  Uri uri;
  if (InternetAddress.tryParse(text)?.type == InternetAddressType.IPv6) {
    uri = Uri(scheme: 'http', host: text);
  } else {
    uri = Uri.tryParse(hasScheme ? text : 'http://$text') ?? (throw invalid);
  }
  if (!const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.host.contains('%') ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw invalid;
  }
  if (uri.scheme == 'http' && !isPrivateHost(uri.host)) {
    throw const FormatException(
      '인터넷에 공개된 주소는 https로 시작해야 합니다. '
      'http는 이 기기, 같은 네트워크, Tailscale 주소에만 쓸 수 있습니다.',
    );
  }
  var path = uri.path.replaceAll(RegExp(r'/+$'), '');
  if (path.endsWith('/v1')) path = path.substring(0, path.length - 3);
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: !hasScheme && !uri.hasPort ? defaultLocalPort : uri.port,
    path: path,
  );
}

/// 사용자의 컴퓨터에서 돌아가는 모델 서버에 연결한다.
/// Ollama, LM Studio, llama.cpp가 함께 지원하는 `/v1/chat/completions` 형식을 쓴다.
class LocalProvider implements AiProvider {
  LocalProvider({
    required this.address,
    required this.model,
    HttpClientFactory? newClient,
  }) : _newClient = newClient ?? http.Client.new;

  final Uri address;
  final String model;
  final HttpClientFactory _newClient;

  String get _name => '모델 서버(${address.authority})';

  Uri _uri(String path) => address.replace(path: '${address.path}$path');

  /// 로컬 모델은 한 번에 읽을 수 있는 양이 적게 잡혀 있는 경우가 많다.
  @override
  int get inputLimit => 8000;

  @override
  Stream<String> complete(AiRequest request) {
    String? finishReason;
    return streamEvents(
      newClient: _newClient,
      serverName: _name,
      // 모델을 메모리에 올리는 동안에는 첫 응답이 늦다.
      timeout: const Duration(minutes: 5),
      describeError: _describe,
      request: () => http.Request('POST', _uri('/v1/chat/completions'))
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          'model': model,
          'stream': true,
          'messages': [
            {'role': 'system', 'content': request.system},
            {'role': 'user', 'content': request.prompt},
          ],
        }),
      onData: (data, emit) {
        if (data == '[DONE]') {
          if (finishReason == 'length') {
            throw const AiException('답이 길어 중간에서 끊겼습니다.', keepsText: true);
          }
          return true;
        }
        final json = jsonDecode(data) as Map<String, dynamic>;
        if (json['error'] != null) {
          throw AiException('$_name에서 오류가 났습니다.${serverMessage(data)}');
        }
        final choices = json['choices'];
        if (choices is! List || choices.isEmpty) return false;
        final choice = choices.first as Map<String, dynamic>;
        finishReason = choice['finish_reason'] as String? ?? finishReason;
        final content = (choice['delta'] as Map?)?['content'];
        if (content is String && content.isNotEmpty) emit(content);
        return false;
      },
    );
  }

  @override
  Future<List<String>> listModels() => fetchModels(
    newClient: _newClient,
    uri: _uri('/v1/models'),
    headers: const {},
    describeError: _describe,
    serverName: _name,
  );

  String _describe(int status, String body) => switch (status) {
    // Ollama는 이 기기에서만 접속하도록 켜져 있으면 다른 이름으로 온 요청을 막는다.
    403 =>
      '$_name가 접속을 거절했습니다. Ollama라면 OLLAMA_HOST 설정으로 '
          '다른 기기의 접속을 허용해야 합니다.',
    404 => '$_name에서 모델을 찾지 못했습니다.${serverMessage(body)}',
    _ => '$_name가 요청을 거절했습니다($status).${serverMessage(body)}',
  };
}
