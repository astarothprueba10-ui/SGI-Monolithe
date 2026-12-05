const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../src/pages/Sales.tsx'),'utf8');

test('Subsanaciones utiliza el estado de carga declarado por Ventas',()=>{
  assert.match(source,/const\s*\[loading,\s*setLoading\]\s*=\s*useState\(false\)/);
  assert.match(source,/<BandejaSubsanaciones\b[^\n]*cargando=\{loading\}/);
  const fetch=source.slice(source.indexOf('const fetchSalesData = async () => {'),source.indexOf('const fetchSalesData = async () => {')+700);
  assert.match(fetch,/setLoading\(true\)/);
  assert.match(fetch,/finally\s*\{\s*setLoading\(false\)/);
});
