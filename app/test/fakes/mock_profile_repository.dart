import 'package:fittrack/data/profile_repository.dart';
import 'package:fittrack/data/result.dart';
import 'package:fittrack/data/user_profile.dart';

import 'mock_data.dart';
import 'mock_network.dart';

/// Тестовый профиль, с задержкой и общей аварией. [user] по умолчанию —
/// полный демо-профиль L4; тест может подставить профиль как из GET /me.
class MockProfileRepository implements ProfileRepository {
  MockProfileRepository(this._network);

  final MockNetwork _network;

  UserProfile user = mockUser;

  @override
  Future<Result<UserProfile>> fetchProfile() async {
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    return Ok(user);
  }
}
