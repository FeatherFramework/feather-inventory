"""Actual generic catalog API and SQLite transactions; MariaDB syntax live pending."""
import sqlite3
import unittest
from pathlib import Path
from lupa.lua54 import LuaRuntime

ROOT=Path(__file__).resolve().parents[1]


class ItemDefinitionsTest(unittest.TestCase):
    def setUp(self):
        self.db=sqlite3.connect(':memory:')
        self.db.row_factory=sqlite3.Row
        self.db.executescript('''CREATE TABLE categories(id INTEGER PRIMARY KEY,name TEXT UNIQUE);
            CREATE TABLE items(id INTEGER PRIMARY KEY,name TEXT UNIQUE,display_name TEXT,description TEXT,
            max_quantity INTEGER,max_stack_size INTEGER,weight REAL,usable INTEGER,category_id INTEGER,
            type TEXT,instance_mode TEXT,archived_at TEXT);''')
        self.lua=LuaRuntime(unpack_returned_tuples=True)
        self.queries=[]
        self.lua.execute('''Config={TrustedItemDefinitionCallers={example={tool=true,food=true}}}
            Result={Ok=function(v) return {ok=true,value=v} end,
                Err=function(c,m,d) return {ok=false,code=c,message=m,details=d} end}
            DB={}
        ''')
        def query(sql,*args):
            self.queries.append(sql)
            sql=sql.replace('ON DUPLICATE KEY UPDATE name=VALUES(name)','ON CONFLICT(name) DO NOTHING').replace(' FOR UPDATE','')
            return self.db.execute(sql,args)
        def one(sql,*args):
            row=query(sql,*args).fetchone()
            return self.lua.table_from(dict(row)) if row else None
        def transaction(fn):
            self.db.execute('BEGIN')
            try:
                result=fn(self.lua.table_from({'exec':lambda sql,*a:query(sql,*a).rowcount,'one':one,'query':lambda sql,*a:self.lua.table_from([self.lua.table_from(dict(row)) for row in query(sql,*a).fetchall()])}))
                self.db.commit() if result else self.db.rollback()
                return result
            except Exception:
                self.db.rollback()
                raise
        self.lua.globals().DB.transaction=transaction
        self.lua.execute((ROOT/'server/services/item_definitions.lua').read_text())

    def tearDown(self):
        self.db.close()

    def ensure(self,resource='example',**overrides):
        item=dict(name='tool',displayName='Tool',description='Description',category='Example',
                  maxQuantity=5,maxStackSize=1,weight=.5,usable=True,instanceMode='unique')
        item.update(overrides)
        return self.lua.globals().ItemDefinitionAPI.Ensure(self.lua.table_from({'items':[item]},recursive=True),resource)

    def test_fresh_and_repeat_preserve_custom_definition(self):
        self.assertTrue(self.ensure()['ok'])
        self.db.execute("UPDATE items SET display_name='Custom',weight=9,usable=0")
        self.db.commit()
        self.assertTrue(self.ensure()['ok'])
        self.assertEqual(tuple(self.db.execute('SELECT display_name,weight,usable FROM items').fetchone()),('Custom',9,0))
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM items').fetchone()[0],1)

    def test_untrusted_caller_and_item_refused_without_writes(self):
        self.assertFalse(self.ensure(resource='other')['ok'])
        self.assertFalse(self.ensure(name='other')['ok'])
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM categories').fetchone()[0],0)

    def test_invalid_fields_refused(self):
        for fields in ({'weight':float('nan')},{'maxStackSize':2},{'name':'bad;sql'},
                       {'usable':1},{'maxQuantity':0},{'instanceMode':'weapon'}):
            self.assertFalse(self.ensure(**fields)['ok'])

    def test_incompatible_existing_mode_refused(self):
        self.assertTrue(self.ensure()['ok'])
        self.db.execute("UPDATE items SET instance_mode='stack'");self.db.commit()
        self.assertEqual(self.ensure()['code'],'definition_incompatible')

    def test_archived_definition_not_reactivated(self):
        self.assertTrue(self.ensure()['ok'])
        self.db.execute("UPDATE items SET archived_at='2026-12-09'");self.db.commit()
        self.assertEqual(self.ensure()['code'],'definition_incompatible')

    def test_later_conflict_rolls_back_entire_batch(self):
        self.assertTrue(self.ensure()['ok'])
        self.db.execute("UPDATE items SET instance_mode='stack'");self.db.commit()
        result=self.lua.execute('''return ItemDefinitionAPI.Ensure({items={
            {name='food',displayName='Food',description='',category='New',maxQuantity=5,maxStackSize=5,weight=1,usable=true,instanceMode='stack'},
            {name='tool',displayName='Tool',description='',category='New',maxQuantity=5,maxStackSize=1,weight=1,usable=true,instanceMode='unique'}
        }},'example')''')
        self.assertFalse(result['ok'])
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM items WHERE name='food'").fetchone()[0],0)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM categories WHERE name='New'").fetchone()[0],0)

    def test_batch_uses_three_statements_for_one_category(self):
        result=self.lua.execute('''return ItemDefinitionAPI.Ensure({items={
            {name='food',displayName='Food',description='',category='Example',maxQuantity=5,maxStackSize=5,weight=1,usable=true,instanceMode='stack'},
            {name='tool',displayName='Tool',description='',category='Example',maxQuantity=5,maxStackSize=1,weight=1,usable=true,instanceMode='unique'}
        }},'example')''')
        self.assertTrue(result['ok'])
        self.assertEqual(len(self.queries),3)

    def test_duplicate_or_sparse_batch_is_refused(self):
        self.assertFalse(self.lua.execute("return ItemDefinitionAPI.Ensure({items={[1]={},[3]={}}},'example')")['ok'])

    def test_database_error_rolls_back_and_does_not_retry(self):
        self.db.execute('DROP TABLE items');self.db.commit()
        self.assertEqual(self.ensure()['code'],'database_unavailable')
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM categories').fetchone()[0],0)
