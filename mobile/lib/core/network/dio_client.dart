import 'dart:async';
import 'package:dio/dio.dart';
import '../config/app_config.dart';
import 'token_storage.dart';

class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.dio,
    required this.tokenStorage,
    required this.onRefreshFailed,
  });

  final Dio dio;
  final TokenStorage tokenStorage;
  final Future<void> Function() onRefreshFailed;

  Completer<String?>? _refreshCompleter;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['skipAuth'] == true) {
      return handler.next(options);
    }
    final token = await tokenStorage.getAccessToken();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    return handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final statusCode = err.response?.statusCode;
    final alreadyRetried = err.requestOptions.extra['retried'] == true;
    final skipAuth = err.requestOptions.extra['skipAuth'] == true;

    if (statusCode != 401 || alreadyRetried || skipAuth) {
      return handler.next(err);
    }

    try {
      final newToken = await _singleFlightRefresh();
      if (newToken == null) {
        return handler.next(err);
      }

      final retryOptions = err.requestOptions;
      retryOptions.extra['retried'] = true;
      retryOptions.headers['Authorization'] = 'Bearer $newToken';

      final response = await dio.fetch(retryOptions);
      return handler.resolve(response);
    } catch (_) {
      return handler.next(err);
    }
  }

  Future<String?> _singleFlightRefresh() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    _refreshCompleter = Completer<String?>();
    try {
      final refreshToken = await tokenStorage.getRefreshToken();
      if (refreshToken == null || refreshToken.isEmpty) {
        await onRefreshFailed();
        _refreshCompleter!.complete(null);
        return null;
      }

      final deviceId = await tokenStorage.getOrCreateDeviceId();
      final refreshDio = Dio(BaseOptions(baseUrl: AppConfig.apiBaseUrl));
      final res = await refreshDio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refreshToken': refreshToken, 'deviceId': deviceId},
      );

      final newAccess = res.data?['accessToken'] as String?;
      final newRefresh = res.data?['refreshToken'] as String?;
      if (newAccess == null || newRefresh == null) {
        await onRefreshFailed();
        _refreshCompleter!.complete(null);
        return null;
      }

      await tokenStorage.saveTokens(
        accessToken: newAccess,
        refreshToken: newRefresh,
      );
      _refreshCompleter!.complete(newAccess);
      return newAccess;
    } on DioException catch (e) {
      // Only force logout on explicit 401 from refresh endpoint; never on network error.
      if (e.response?.statusCode == 401) {
        await onRefreshFailed();
      }
      _refreshCompleter!.complete(null);
      return null;
    } finally {
      _refreshCompleter = null;
    }
  }
}

Dio createDio({
  required TokenStorage tokenStorage,
  required Future<void> Function() onRefreshFailed,
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'Content-Type': 'application/json'},
    ),
  );

  dio.interceptors.add(
    AuthInterceptor(
      dio: dio,
      tokenStorage: tokenStorage,
      onRefreshFailed: onRefreshFailed,
    ),
  );

  return dio;
}
