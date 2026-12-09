// Answers every HTTP request with one PNG, so a widget test that renders an
// `Image.network` downloads and decodes a real image without the internet.
//
//   HttpOverrides.global = ServePng();          // a 1×1 transparent pixel
//   addTearDown(() => HttpOverrides.global = null);
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Answers every request with [png]: enough of dart:io's HttpClient for
/// `Image.network` (and `precacheImage`) to load an image in a test.
class ServePng extends HttpOverrides {
  ServePng([Uint8List? png]) : png = png ?? onePixelPng;
  final Uint8List png;

  /// A 1×1 transparent PNG.
  static final Uint8List onePixelPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  @override
  HttpClient createHttpClient(SecurityContext? context) => _PngClient(png);
}

class _PngClient implements HttpClient {
  _PngClient(this.png);
  final Uint8List png;

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _PngRequest(png);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PngRequest implements HttpClientRequest {
  _PngRequest(this.png);
  final Uint8List png;

  @override
  Future<HttpClientResponse> close() async => _PngResponse(png);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PngResponse extends Stream<List<int>> implements HttpClientResponse {
  _PngResponse(this.png);
  final Uint8List png;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => png.length;

  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(png).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
