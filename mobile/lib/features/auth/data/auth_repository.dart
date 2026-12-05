import 'package:dio/dio.dart';
import '../../../core/network/token_storage.dart';

class GeoItem {
  const GeoItem({required this.id, required this.name, this.code});
  final int id;
  final String name;
  final String? code;

  factory GeoItem.fromJson(Map<String, dynamic> json) => GeoItem(
        id: json['id'] as int,
        name: json['name'] as String,
        code: json['code'] as String?,
      );
}

class AuthRepository {
  AuthRepository(this._dio, this._storage);

  final Dio _dio;
  final TokenStorage _storage;

  Future<List<GeoItem>> getCountries() async {
    final res = await _dio.get<List<dynamic>>(
      '/geo/countries',
      options: Options(extra: {'skipAuth': true}),
    );
    return (res.data ?? [])
        .map((e) => GeoItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<GeoItem>> getStates(int countryId) async {
    final res = await _dio.get<List<dynamic>>(
      '/geo/states',
      queryParameters: {'countryId': countryId},
      options: Options(extra: {'skipAuth': true}),
    );
    return (res.data ?? [])
        .map((e) => GeoItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<GeoItem>> getDistricts(int stateId) async {
    final res = await _dio.get<List<dynamic>>(
      '/geo/districts',
      queryParameters: {'stateId': stateId},
      options: Options(extra: {'skipAuth': true}),
    );
    return (res.data ?? [])
        .map((e) => GeoItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Map<String, dynamic>> register({
    required String name,
    required String email,
    required String phone,
    required String dateOfBirth,
    required int countryId,
    required int stateId,
    required int districtId,
    required String password,
    required String confirmPassword,
  }) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final res = await _dio.post<Map<String, dynamic>>(
      '/auth/register',
      data: {
        'name': name,
        'email': email,
        'phone': phone,
        'dateOfBirth': dateOfBirth,
        'countryId': countryId,
        'stateId': stateId,
        'districtId': districtId,
        'password': password,
        'confirmPassword': confirmPassword,
        'deviceId': deviceId,
      },
      options: Options(extra: {'skipAuth': true}),
    );
    final data = res.data!;
    await _storage.saveTokens(
      accessToken: data['accessToken'] as String,
      refreshToken: data['refreshToken'] as String,
    );
    return data;
  }

  Future<Map<String, dynamic>> login({
    required String identifier,
    required String password,
  }) async {
    final deviceId = await _storage.getOrCreateDeviceId();
    final res = await _dio.post<Map<String, dynamic>>(
      '/auth/login',
      data: {
        'identifier': identifier,
        'password': password,
        'deviceId': deviceId,
      },
      options: Options(extra: {'skipAuth': true}),
    );
    final data = res.data!;
    await _storage.saveTokens(
      accessToken: data['accessToken'] as String,
      refreshToken: data['refreshToken'] as String,
    );
    return data;
  }

  Future<Map<String, dynamic>> forgotPasswordVerify({
    required String email,
    required String dateOfBirth,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/auth/forgot-password/verify',
      data: {'email': email, 'dateOfBirth': dateOfBirth},
      options: Options(extra: {'skipAuth': true}),
    );
    return res.data!;
  }

  Future<void> resetPassword({
    required String resetToken,
    required String newPassword,
    required String confirmPassword,
  }) async {
    await _dio.post<Map<String, dynamic>>(
      '/auth/forgot-password/reset',
      data: {
        'resetToken': resetToken,
        'newPassword': newPassword,
        'confirmPassword': confirmPassword,
      },
      options: Options(extra: {'skipAuth': true}),
    );
  }

  Future<void> logout({String? fcmToken}) async {
    final refreshToken = await _storage.getRefreshToken();
    try {
      await _dio.post<void>(
        '/auth/logout',
        data: {
          if (refreshToken != null) 'refreshToken': refreshToken,
          if (fcmToken != null) 'fcmToken': fcmToken,
        },
      );
    } finally {
      await _storage.clearTokens();
    }
  }

  Future<Map<String, dynamic>> getProfile() async {
    final res = await _dio.get<Map<String, dynamic>>('/users/me');
    return res.data!;
  }
}
