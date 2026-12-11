// Sprint 4 - Backoffice Finance/Financing wiring regression.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const read=(p)=>readFileSync(new URL(p,import.meta.url),'utf8');

test('Finanzas removes demo financial data and uses real movements',()=>{
  const finance=read('../src/pages/Finance.tsx');
  for(const symbol of ['FINANCE_ENTRIES','CASHFLOW','RECEIVABLES','data/finance','data/financing'])
    assert.ok(!finance.includes(symbol),symbol);
  assert.match(finance,/crmBackend\.listarHistorialFinanciero/);
  assert.match(finance,/direccion:tab==='egresos'\?'EGRESO':direccion/);
  assert.match(finance,/tab==='ingresos'&&<Gate permission="finance.view">/);
  assert.match(finance,/subtab==='cuotas'&&<CuotasFinanzasPanel/);
  const cuotas=read('../src/components/finance/CuotasFinanzasPanel.tsx');
  assert.match(cuotas,/<VouchersCuotasPanel destino="CUOTA"/);
  assert.doesNotMatch(finance,/<(?:AplicacionesPagosPanel|ConciliacionIntegralPanel|IncidenciasFinanzasPanel)\b/);
  assert.doesNotMatch(finance,/supabase\.rpc|service_role/);
  assert.doesNotMatch(finance,/Nuevo movimiento|Ingresos vs\. egresos/);
});

test('Financiamiento lists real plans, balances and installments with no duplicate voucher section',()=>{
  const financing=read('../src/pages/Financing.tsx');
  const cartera=read('../src/components/financing/CarteraFinanciamientoPanel.tsx');
  assert.match(financing,/CarteraFinanciamientoPanel/);
  assert.match(cartera,/AlertasCuotasPanel/);
  assert.match(cartera,/RevisionClausulaPanel/);
  assert.match(cartera,/id:\s*'ALERTAS'\s*,\s*label:\s*'Alertas de cuotas Vencidas'/);
  assert.match(cartera,/const tabUrl = searchParams\.get\('tab'\)/);
  assert.match(cartera,/tabUrl === 'alertas'/);
  assert.doesNotMatch(cartera,/Cartera real · saldos provenientes de pagos aplicados/);
  assert.doesNotMatch(financing,/<AlertasCuotasPanel|<RevisionClausulaPanel/);
  for(const symbol of ['FINANCING_PLANS','INSTALLMENTS','financingService','VouchersCuotasPanel','demo'])
    assert.ok(!financing.includes(symbol),symbol);
  assert.match(cartera,/listarCarteraFinancieraReal/);
  assert.match(cartera,/saldoFinanciamiento/);
  assert.match(cartera,/inicialPorConciliar/);
  assert.match(cartera,/cuotasExigibles/);
});

test('API endpoints enforce JWT permissions, SQL actor guards and no public EXECUTE',()=>{
  const controller=read('../../../services/core-service/src/main/java/monolithe/core_service/controller/CrmVentaController.java');
  const service=read('../../../services/core-service/src/main/java/monolithe/core_service/service/CrmVentaService.java');
  const migration=read('../../../database/migrations/102_finanzas_cartera_movimientos_reales_v1.sql');
  const fix=read('../../../database/migrations/103_finanzas_busqueda_movimientos_consistente_v1.sql');
  assert.match(controller,/GetMapping\("\/financiamiento\/cartera"\)\s*@PreAuthorize\("hasAuthority\('financing\.view'\) and \(hasAuthority\('sales\.view'\) or \(hasAuthority\('ROLE_FINANZAS'\) and hasAuthority\('finance\.view'\) and hasAuthority\('financing\.view'\)\)\)"\)/);
  const permisos=read('../../../database/migrations/348_financiamiento_permiso_independiente.sql');
  assert.match(permisos,/sgi_avisos_privado\.finanzas_cartera/);
  assert.match(permisos,/ARRAY\['FINANZAS'\]/);
  assert.match(permisos,/permiso\(p_actor,'finance\.view'\)/);
  assert.match(permisos,/permiso\(p_actor,'financing\.view'\)/);
  assert.doesNotMatch(permisos,/CREATE OR REPLACE FUNCTION public\.fn_crm_puede_consultar_venta_v1/);
  assert.match(controller,/GetMapping\("\/finanzas\/movimientos"\)[\s\S]*?hasAuthority\('finance\.view'\)/);
  assert.match(controller,/carteraFinancieraReal\(obtenerActor\(jwt\)/);
  assert.match(controller,/movimientosFinancierosReales\(obtenerActor\(jwt\)/);
  assert.match(service,/sp_fin_cartera_backoffice_v3/);
  assert.match(service,/sp_fin_movimientos_backoffice_v1/);
  assert.match(migration,/sp_crm_saldo_venta_v1\(p_actor,v_fila\.id_venta\)/);
  assert.match(migration,/sp_crm_cronograma_venta_v4\(p_actor,v_fila\.id_venta\)/);
  assert.match(migration,/fn_crm_puede_consultar_venta_v1\(p_actor,v\.id_venta\)/);
  assert.match(migration,/FROM PUBLIC,anon,authenticated/);
  assert.match(migration,/TO sigi_app_user/);
  assert.match(fix,/LEFT JOIN public\.ven_ventas v ON v\.id_venta=p\.id_venta/);
  const historial=read('../../../database/migrations/219_finanzas_ventas_rechazadas_v1.sql');
  assert.match(controller,/@GetMapping\("\/finanzas\/historial-financiero"\)\s*@PreAuthorize\("hasAuthority\('finance.view'\)"\)/);
  assert.match(controller,/service\.historialFinanciero\(obtenerActor\(jwt\)/);
  assert.match(service,/sgi_finanzas_privado\.sp_fin_historial_financiero_v4/);
  assert.match(historial,/fn_usuario_tiene_permiso_seguridad\(p_actor,'finance.view'::varchar\)/);
  assert.match(historial,/FROM public\.fin_movimientos/);
  assert.match(historial,/REVOKE ALL ON FUNCTION sgi_finanzas_privado\.sp_fin_historial_financiero_v4[^\n]* FROM PUBLIC,anon,authenticated/);
  assert.match(historial,/GRANT EXECUTE ON FUNCTION sgi_finanzas_privado\.sp_fin_historial_financiero_v4[^\n]* TO sgi_backend_user,sigi_app_user/);
});

test('Backend financial data is reached through Core API only',()=>{
  const api=read('../src/services/crmBackend.ts');
  assert.match(api,/\/crm\/financiamiento\/cartera/);
  assert.match(api,/\/crm\/finanzas\/movimientos/);
  assert.match(api,/listarHistorialFinanciero:[\s\S]*?coreApi\.get<CrmHistorialFinanciero>\(\s*\x60\/crm\/finanzas\/historial-financiero/);
  const panel=read('../src/components/financing/CarteraFinanciamientoPanel.tsx');
  for(const symbol of ['supabase.rpc','service_role','getInstallments(2)'])
    assert.ok(!panel.includes(symbol),symbol);
});
