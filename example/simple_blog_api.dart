import 'dart:io';

import 'package:harpy/harpy.dart';

/// Starts a local blog API backed by an in-memory collection.
Future<void> main() async {
  final posts = <int, Map<String, Object?>>{
    1: {'id': 1, 'title': 'Welcome to Harpy', 'content': 'My first post'},
  };
  var nextId = 2;

  Future<Map<String, Object?>?> readPost(Request request) async {
    try {
      final body = await request.json();
      if (body case {
        'title': final String title,
        'content': final String content,
      } when title.trim().isNotEmpty && content.trim().isNotEmpty) {
        return {'title': title.trim(), 'content': content};
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  final app = Harpy()
    ..get('/', (_, res) => res.json({'message': 'Simple Blog API'}))
    ..get('/posts', (_, res) => res.json({'posts': posts.values.toList()}))
    ..get('/posts/:id', (req, res) {
      final id = int.tryParse(req.params['id'] ?? '');
      final post = posts[id];
      return post == null
          ? res.notFound({'error': 'Post not found'})
          : res.json(post);
    })
    ..post('/posts', (req, res) async {
      final values = await readPost(req);
      if (values == null) {
        return res.badRequest({'error': 'Provide a title and content'});
      }
      final id = nextId++;
      final post = posts[id] = {'id': id, ...values};
      return res.created(post);
    })
    ..put('/posts/:id', (req, res) async {
      final id = int.tryParse(req.params['id'] ?? '');
      if (id == null || !posts.containsKey(id)) {
        return res.notFound({'error': 'Post not found'});
      }
      final values = await readPost(req);
      if (values == null) {
        return res.badRequest({'error': 'Provide a title and content'});
      }
      final post = posts[id] = {'id': id, ...values};
      return res.json(post);
    })
    ..delete('/posts/:id', (req, res) {
      final id = int.tryParse(req.params['id'] ?? '');
      return posts.remove(id) == null
          ? res.notFound({'error': 'Post not found'})
          : res.noContent();
    });

  await app.listen(host: '127.0.0.1', port: 3001);
  stdout.writeln('Blog API listening on http://127.0.0.1:3001');
}
