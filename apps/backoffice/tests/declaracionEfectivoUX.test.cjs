const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const ts=require('typescript');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../src',p),'utf8');
test('plantilla de efectivo única, con datos comerciales y sin IDs de base de datos',()=>{
 const s=read('utils/constanciaEfectivo.tsx');
 for(const c of ['SEPARACION','INICIAL','CONTADO','CUOTAS','#0E1F33','#C39A47','#C7D8E8','datos.cliente','datos.proyecto','datos.lotes','REFERENCIA DOCUMENTAL','PENDIENTE DE VERIFICACIÓN POR FINANZAS','Total declarado'])
  assert.ok(s.includes(c),c);
 assert.doesNotMatch(s,/datos\.idProspecto|datos\.idLote|Prospecto: \{prospecto\}/);
 assert.equal((s.match(/await pdf\(/g)||[]).length,1);
 assert.match(s,/DECLARACION-EFECTIVO-PENDIENTE-/);
});
test('cada generación proporciona datos comerciales y cuotas con importes',()=>{
 const sales=read('pages/Sales.tsx'),multi=read('components/sales/FormalizacionMultiplePanel.tsx'),cuota=read('components/finance/NuevoVoucherCuotaModal.tsx'),ini=read('components/finance/NuevoVoucherInicialModal.tsx');
 assert.match(sales,/cliente:clienteOperacion\?\.nombre_completo/);
 assert.match(sales,/lotes:\[solicitud\.codigoLote\]/);
 assert.match(multi,/lotes:\[d\.lote\.codigoLote\]/);
 assert.match(cuota,/proyecto:venta\.proyecto/);
 assert.match(cuota,/numero:c\.numero_cuota,centavos:Math\.round/);
 assert.match(ini,/proyecto:plan\.proyecto/);
});
test('TSX modificado se analiza sintácticamente y utiliza etiquetas legibles',()=>{
 const paths=['utils/constanciaEfectivo.tsx','pages/Sales.tsx','components/sales/FormalizacionMultiplePanel.tsx','components/finance/NuevoVoucherCuotaModal.tsx','components/finance/NuevoVoucherInicialModal.tsx','components/finance/VouchersCuotasPanel.tsx','components/finance/CobrosVentasPendientesPanel.tsx','components/sales/ComprobanteSeparacionPreview.tsx','components/sales/DetalleVentaAmpliadoPanel.tsx','components/sales/SubsanacionesVentaPanel.tsx'];
 for(const p of paths){
 const s=read(p);
 const result=ts.transpileModule(s,{fileName:p,reportDiagnostics:true,compilerOptions:{jsx:ts.JsxEmit.ReactJSX,target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}});
 assert.equal((result.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error).length,0,p);
 if(/VouchersCuotasPanel|CobrosVentasPendientesPanel|ComprobanteSeparacionPreview|DetalleVentaAmpliadoPanel|SubsanacionesVentaPanel/.test(p)) assert.match(s,/nombreVisibleComprobante\(/);
 }
});
