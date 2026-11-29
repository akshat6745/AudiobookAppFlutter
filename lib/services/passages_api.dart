import '../models/saved_passage.dart';
import 'api_client.dart';

class PassagesApi {
  Future<List<SavedPassage>> list(String novelSlug) async {
    final res = await apiClient.get(
      '/user/passages',
      queryParameters: {'novelName': novelSlug},
    );
    final data = res.data as Map<String, dynamic>;
    return (data['passages'] as List<dynamic>? ?? const [])
        .map((e) => SavedPassage.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// [paragraphIndex] is the backend index (title not counted).
  Future<SavedPassage> save({
    required String novelSlug,
    required int chapterNumber,
    required int paragraphIndex,
    required String text,
  }) async {
    final res = await apiClient.post('/user/passages', data: {
      'novelName': novelSlug,
      'chapterNumber': chapterNumber,
      'paragraphIndex': paragraphIndex,
      'text': text,
    });
    return SavedPassage.fromJson(res.data as Map<String, dynamic>);
  }

  Future<void> delete(String id) =>
      apiClient.delete('/user/passages/${Uri.encodeComponent(id)}');
}

final passagesApi = PassagesApi();
