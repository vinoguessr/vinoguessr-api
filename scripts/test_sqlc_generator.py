import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('sqlc_swift', Path(__file__).parent / 'sqlc/generate-swift.py')
plugin = importlib.util.module_from_spec(spec)
spec.loader.exec_module(plugin)


def column(name='id', kind='uuid', not_null=True):
    return {'name': name, 'type': {'name': kind}, 'not_null': not_null}


def request(command=':many', params=None, columns=None):
    return {'catalog': {'schemas': []}, 'queries': [{
        'name': 'FindUser', 'cmd': command, 'text': 'SELECT id FROM users WHERE id=$1',
        'params': params if params is not None else [{'number': 1, 'column': column()}],
        'columns': columns if columns is not None else [column()], 'comments': [],
    }]}


class SQLCGeneratorTests(unittest.TestCase):
    def test_binds_typed_values_on_both_session_variants(self):
        result = plugin.generate(request())
        self.assertIn('_ arg1: UUID', result)
        self.assertEqual(result.count('db.query(FindUserRow.self, sql, arg1)'), 2)
        self.assertIn('var id: UUID', result)

    def test_nullable_values_remain_nullable(self):
        self.assertEqual(plugin.swift_type(column(kind='timestamptz', not_null=False), set()), 'Date?')
        self.assertEqual(plugin.swift_type(column(kind='bytea'), set()), 'Data')

    def test_unknown_types_and_arrays_fail(self):
        with self.assertRaisesRegex(ValueError, 'Unsupported PostgreSQL type'):
            plugin.swift_type(column(kind='unrecognized'), set())
        with self.assertRaisesRegex(ValueError, 'Unsupported array'):
            plugin.swift_type(dict(column(), is_array=True), set())

    def test_parameter_gaps_and_duplicates_fail(self):
        for numbers in ([2], [1, 1]):
            with self.subTest(numbers=numbers), self.assertRaisesRegex(ValueError, 'Non-contiguous'):
                plugin.generate(request(params=[{'number': n, 'column': column()} for n in numbers]))

    def test_one_returns_optional_and_exec_preserves_count(self):
        self.assertIn('async throws -> FindUserRow?', plugin.generate(request(command=':one')))
        self.assertIn('return rows.first', plugin.generate(request(command=':one')))
        result = plugin.generate(request(command=':execrows', columns=[]))
        self.assertIn('async throws -> Int', result)
        self.assertIn('db.execute(sql, arg1)', result)

    def test_domain_result_shape_is_checked_and_converted(self):
        value = request()
        value['queries'][0]['comments'] = ['swift-result: User']
        models = {'User': {'fields': ['id']}}
        self.assertIn('User(id: row.id)', plugin.generate(value, models))
        with self.assertRaisesRegex(ValueError, 'Result columns do not match'):
            plugin.generate(value, {'User': {'fields': ['id', 'createdAt']}})

    def test_sql_literals_cannot_interpolate_swift(self):
        self.assertEqual(plugin.swift_literal('SELECT \\(value), "x"\n\x01'), '"SELECT \\\\(value), \\"x\\"\\n\\u{1}"')

    def test_invalid_identifiers_and_duplicate_result_columns_fail(self):
        with self.assertRaises(ValueError):
            plugin.identifier('a); fatalError()')
        with self.assertRaisesRegex(ValueError, 'Duplicate result columns'):
            plugin.generate(request(columns=[column(), column()]))


if __name__ == '__main__':
    unittest.main()
