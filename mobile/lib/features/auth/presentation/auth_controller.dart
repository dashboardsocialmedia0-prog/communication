import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/token_storage.dart';
import '../data/auth_repository.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthState {
  const AuthState({
    required this.status,
    this.user,
    this.offlineMode = false,
  });

  final AuthStatus status;
  final Map<String, dynamic>? user;
  final bool offlineMode;

  AuthState copyWith({
    AuthStatus? status,
    Map<String, dynamic>? user,
    bool? offlineMode,
  }) =>
      AuthState(
        status: status ?? this.status,
        user: user ?? this.user,
        offlineMode: offlineMode ?? this.offlineMode,
      );
}

final Provider<TokenStorage> tokenStorageProvider = Provider<TokenStorage>(
  (_) => TokenStorage(const FlutterSecureStorage()),
);

final Provider<Dio> dioProvider = Provider<Dio>((ref) {
  final storage = ref.watch(tokenStorageProvider);
  return createDio(
    tokenStorage: storage,
    onRefreshFailed: () async {
      await storage.clearTokens();
      ref.read(authControllerProvider.notifier).forceUnauthenticated();
    },
  );
});

final Provider<AuthRepository> authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(dioProvider),
    ref.watch(tokenStorageProvider),
  );
});

final StateNotifierProvider<AuthController, AuthState> authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(
    ref.watch(authRepositoryProvider),
    ref.watch(tokenStorageProvider),
  );
});

class AuthController extends StateNotifier<AuthState> {
  AuthController(this._repo, this._storage)
      : super(const AuthState(status: AuthStatus.unknown));

  final AuthRepository _repo;
  final TokenStorage _storage;

  /// Cold-start bootstrap gate:
  /// - If tokens exist and profile/refresh succeeds -> authenticated.
  /// - If network fails -> NEVER log out; keep authenticated in offlineMode.
  /// - If refresh returns 401 or no tokens -> unauthenticated (go to Login).
  Future<void> bootstrap() async {
    final access = await _storage.getAccessToken();
    final refresh = await _storage.getRefreshToken();
    if (access == null && refresh == null) {
      state = const AuthState(status: AuthStatus.unauthenticated);
      return;
    }

    try {
      final profile = await _repo.getProfile();
      state = AuthState(status: AuthStatus.authenticated, user: profile);
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await _storage.clearTokens();
        state = const AuthState(status: AuthStatus.unauthenticated);
      } else {
        // Network failure must never log the user out
        state = const AuthState(
          status: AuthStatus.authenticated,
          offlineMode: true,
        );
      }
    }
  }

  Future<void> login(String identifier, String password) async {
    final res = await _repo.login(identifier: identifier, password: password);
    state = AuthState(
      status: AuthStatus.authenticated,
      user: res['user'] as Map<String, dynamic>?,
    );
  }

  Future<void> register({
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
    final res = await _repo.register(
      name: name,
      email: email,
      phone: phone,
      dateOfBirth: dateOfBirth,
      countryId: countryId,
      stateId: stateId,
      districtId: districtId,
      password: password,
      confirmPassword: confirmPassword,
    );
    state = AuthState(
      status: AuthStatus.authenticated,
      user: res['user'] as Map<String, dynamic>?,
    );
  }

  Future<void> signOut({String? fcmToken}) async {
    await _repo.logout(fcmToken: fcmToken);
    state = const AuthState(status: AuthStatus.unauthenticated);
  }

  void forceUnauthenticated() {
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}
