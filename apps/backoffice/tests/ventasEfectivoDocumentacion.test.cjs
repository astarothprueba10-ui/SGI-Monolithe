const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const ts=require('typescript');
const {validarPagoVenta}=require('../src/utils/crmPagoVenta.ts');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../src',p),'utf8');

test('efectivo sin comprobante es válido; los demás medios conservan evidencia obligatoria',()=>{
  assert.equal(validarPagoVenta('EFECTIVO','',[]),null);
  for(const metodo of ['TRANSFERENCIA','DEPOSITO','YAPE_PLIN','OTRO'])
    assert.notEqual(validarPagoVenta(metodo,'OP-1',[]),null);
  assert.notEqual(validarPagoVenta('EFECTIVO','',[{name:'mal.exe',size:100,type:'application/octet-stream'}]),null);
  assert.equal(validarPagoVenta('EFECTIVO','',[{name:'recibo.pdf',size:100,type:'application/pdf'}]),null);
});
test('la venta individual y múltiple conservan evidencia interna de efectivo pendiente de revisión',()=>{
  const sales=read('pages/Sales.tsx');
  const multi=read('components/sales/FormalizacionMultiplePanel.tsx');
  assert.ok(sales.includes("const archivosVentaObligatorios = formPaymentMethod !== 'EFECTIVO'"));
  assert.ok(sales.includes("formPaymentMethod==='EFECTIVO' && importe>0 && archivosPago.length===0"));
  assert.ok(multi.includes('d.archivo?[d.archivo]:[]'));
  assert.ok(multi.includes("importe>0&&d.metodo==='EFECTIVO'&&!archivo"));
  assert.ok(multi.includes('if(d.archivo){'));
  assert.ok(read('utils/constanciaEfectivo.tsx').includes('PENDIENTE DE VERIFICACIÓN POR FINANZAS'));
});
test('DNI del cónyuge se presenta antes de los nombres y usa el servicio existente',()=>{
  const src=read('components/sales/EditarDatosCompradorModal.tsx');
  const section=src.slice(src.indexOf('Datos del cónyuge</h3>'));
  assert.ok(section.indexOf('Número de documento *')<section.indexOf("['nombres','Nombres *'"));
  assert.ok(src.includes("lookupLeadIdentity('DNI',dni,controller.signal)"));
  assert.ok(src.includes('controller.abort()'));
  assert.ok(src.includes("c.tipoDocumento==='DNI'&&c.numeroDocumento===dni"));
});
test('filtros de solicitudes, firmas y anexos mantienen los permisos y revisión de PDF',()=>{
  const cambios=read('components/sales/CambiosReservaPanel.tsx');
  const firmas=read('components/sales/ContratosPendientesPanel.tsx');
  const anexos=read('components/sales/DocumentacionContratosPanel.tsx');
  assert.ok(cambios.includes('visibles.map'));
  assert.ok(cambios.includes('s.puedeDecidir'));
  assert.ok(firmas.includes("filtro==='CON_PDF'?c.tieneEvidencia:!c.tieneEvidencia"));
  assert.ok(firmas.includes('permission="sales.approve"'));
  assert.ok(firmas.includes('documentoRevisado !=='));
  assert.ok(anexos.includes('c.tienePlanoLote&&c.tieneMemoriaDescriptiva'));
  assert.ok(anexos.includes("c.estadoContrato==='VIGENTE'"));
});
test('archivos TSX modificados se pueden analizar sintácticamente',()=>{
  for(const file of ['pages/Sales.tsx',...['FormalizacionMultiplePanel','EditarDatosCompradorModal','SalesStatusFilter','CambiosReservaPanel','ContratosPendientesPanel','DocumentacionContratosPanel','AnexosContratoPanel','ContratoPdfUploader'].map(n=>'components/sales/'+n+'.tsx')]){
    const result=ts.transpileModule(read(file),{fileName:file,reportDiagnostics:true,compilerOptions:{jsx:ts.JsxEmit.ReactJSX,target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}});
    const errors=(result.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error);
    assert.equal(errors.length,0,file+': '+errors.map(d=>ts.flattenDiagnosticMessageText(d.messageText,' ')).join('; '));
  }
});
