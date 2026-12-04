import 'dart:io';

import 'package:harpy/harpy.dart';

/// Starts a local product catalog with read-only routes.
Future<void> main() async {
  const products = {
    '1': {'name': 'Gaming Laptop', 'priceInCents': 129999},
    '2': {'name': 'Wireless Mouse', 'priceInCents': 2999},
  };
  final app = Harpy()
    ..get(
      '/api/products',
      (_, res) => res.json({
        'products': [
          for (final entry in products.entries)
            {'id': entry.key, ...entry.value},
        ],
      }),
    )
    ..get('/api/products/:id', (req, res) {
      final id = req.params['id'];
      final product = products[id];
      return product == null
          ? res.notFound({'error': 'Product not found'})
          : res.json({'id': id, ...product});
    });

  await app.listen(host: '127.0.0.1', port: 3002);
  stdout.writeln('Product catalog listening on http://127.0.0.1:3002');
}
