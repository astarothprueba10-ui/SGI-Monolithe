// Sprint 4 · 5.4.6. Contract smoke checks; no external services or credentials.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (file) => readFileSync(new URL(file, import.meta.url), 'utf8');

test('Portal routes resolve real payment and document pages', () => {
  const routes = read('../src/App.tsx');
  assert.match(routes, /path="pagos" element={<Pagos \/>}/);
  assert.match(routes, /path="documentos" element={<Documentos \/>}/);
  assert.doesNotMatch(routes, /path="pagos" element={<PortalFeaturePending/);
  assert.doesNotMatch(routes, /path="documentos" element={<PortalFeaturePending/);
});

test('Core API is proxied to the private Docker service, not browser localhost', () => {
  const client = read('../src/lib/portalCoreApi.ts');
  const vite = read('../vite.config.ts');
  const compose = read('../../../docker-compose.yml');
  assert.match(client, /VITE_CORE_API_URL \?\? '\/api\/core'/);
  assert.match(vite, /'\/api\/core': \{/);
  assert.match(vite, /CORE_PROXY_TARGET/);
  assert.match(vite, /'import\.meta\.env\.VITE_CORE_API_URL'/);
  const portal = compose.split('  portal-cliente:')[1].split('  backoffice:')[0];
  assert.match(portal, /VITE_CORE_API_URL:\s*\/api\/core/);
  assert.match(portal, /CORE_PROXY_TARGET:\s*http:\/\/core-service:8083/);
  assert.match(portal, /depends_on:[\s\S]*- core-service/);
});

test('Client requests use JWT and no caching; no service_role key in browser', () => {
  const client = read('../src/lib/portalCoreApi.ts');
  const upload = read('../src/components/portal/RegistrarPagoForm.tsx');
  const docs = read('../src/pages/portal/Documentos.tsx');
  assert.match(client, /Authorization: `Bearer \$\{token\}`/);
  assert.match(client, /cache: 'no-store'/);
  assert.doesNotMatch(client, /'Cache-Control':\s*'no-store'/);
  // La cabecera Cache-Control no se permite en el preflight del Core;
  // fetch(cache) y CacheControl.noStore() bastan para no persistir datos.
  assert.match(upload, /uploadToSignedUrl/);
  assert.match(docs, /url-firmada/);
  for (const s of [client,upload,docs]) {
    assert.doesNotMatch(s, /SUPABASE_SECRET_KEY|SERVICE_ROLE_KEY|service_role/);
  }
});

test('Portal pages do not import the legacy demo dataset', () => {
  for (const p of ['Inicio','MiLote','Cronograma','Pagos','Documentos']) {
    assert.doesNotMatch(read(`../src/pages/portal/${p}.tsx`),
      /from ['"][^'"]*data\/portal['"]/);
  }
  assert.doesNotMatch(read('../src/components/portal/AlertasPanel.tsx'),
    /from ['"][^'"]*data\/portal['"]/);
});

test('Backend limits portal endpoints by role and private signed PDFs', () => {
  const controller=read('../../../services/core-service/src/main/java/monolithe/core_service/controller/PortalClienteController.java');
  const signing=read('../../../services/core-service/src/main/java/monolithe/core_service/service/PortalDocumentoStorageService.java');
  assert.match(controller, /hasAuthority\('ROLE_CLIENTE'\)/);
  assert.match(controller, /CacheControl\.noStore\(\)/);
  assert.match(signing, /TTL_SECONDS = 120/);
  assert.match(signing, /contratos-firmados-private/);
});


test('Temporary CLIENTE credentials require password change before any portal page', () => {
  const login = read('../src/components/LoginForm.tsx');
  const routes = read('../src/App.tsx');
  const screen = read('../src/pages/ChangePassword.tsx');
  const session = read('../src/lib/portalSession.ts');
  const coreGuard = read('../../../services/core-service/src/main/java/monolithe/core_service/config/SecurityConfig.java');
  const authGuard = read('../../../services/auth-service/src/main/java/monolithe/auth_service/config/SecurityConfig.java');
  const retorno = read('../src/lib/portalReturnPath.ts');
  assert.match(login, /const retorno=destinoPortalPermitido\(params\.get\('retorno'\)\)/);
  assert.match(login, /navigate\(data\.requiereCambioPassword \? rutaConRetorno\('\/cambiar-contrasena',retorno\) : retorno/);
  assert.match(routes, /estado === 'password-change-required'[\s\S]*rutaConRetorno\('\/cambiar-contrasena',retorno\)/);
  assert.match(retorno, /path==='\/portal\/pagos'/);
  assert.match(retorno, /return '\/portal'/);
  assert.match(retorno, /encodeURIComponent\(seguro\)/);
  assert.match(login, /data\.autoridades\.includes\('ROLE_CLIENTE'\)/);
  assert.match(routes, /path="\/cambiar-contrasena"/);
  assert.match(routes, /RequirePasswordChange/);
  assert.match(routes, /estado === 'password-change-required'/);
  assert.match(routes, /<RequireAuth>/);
  assert.match(session, /user\.autoridades\.includes\('ROLE_CLIENTE'\)/);
  assert.match(session, /user\.requiereCambioPassword \? 'password-change-required' : 'authenticated'/);
  assert.match(screen, /authApi\.post<void>\('\/change-password'/);
  assert.match(screen, /Authorization: `Bearer \$\{accessToken\}`/);
  assert.match(screen, /clearPortalSession\(\)/);
  assert.match(coreGuard, /password_change_required/);
  assert.match(authGuard, /password_change_required/);
});

test('Portal recovery uses client document, private registered email and OTP', () => {
  const forgot = read('../src/pages/ForgotPassword.tsx');
  const reset = read('../src/pages/ResetPassword.tsx');
  const authController = read('../../../services/auth-service/src/main/java/monolithe/auth_service/controller/AuthController.java');
  const recovery = read('../../../services/auth-service/src/main/java/monolithe/auth_service/service/PasswordResetService.java');
  assert.match(forgot, /PORTAL_DOCUMENTO_REGEX\[tipoDocumento\]/);
  assert.match(forgot, /origen: 'PORTAL_CLIENTE'/);
  assert.doesNotMatch(forgot, /correoDestino|emailDestino|destinatario|setCorreoEnmascarado/);
  assert.match(forgot, /correoEnmascarado: string \| null/);
  assert.match(forgot, /setCorreoReferencial\(respuesta\.correoEnmascarado \?\? null\)/);
  assert.match(forgot, /\{correoReferencial\}/);
  assert.match(forgot, /correoReferencial \? \(/);
  assert.match(forgot, /Si existe una cuenta CLIENTE asociada al documento/);
  assert.match(forgot, /correo principal.*registrado|correo principal.*figura/s);
  assert.match(authController, /enmascararCorreo\(resultado\.correo\(\)\)/);
  assert.doesNotMatch(authController, /"PORTAL_CLIENTE"\.equals\(solicitud\.getOrigen\(\)\)\s*\? null/);
  assert.match(recovery, /passwordRecoveryProcedureRepository\s*\.solicitarRecuperacion\(/);
  assert.match(reset, /'\/reset-password\/confirm'/);
  assert.match(reset, /clearPortalSession\(\)/);
});


test('Payment form prevents overlapping submissions and keeps the uploaded reference on retry', () => {
  const form = read('../src/components/portal/RegistrarPagoForm.tsx');
  const page = read('../src/pages/portal/Pagos.tsx');
  assert.match(form, /const enCurso = useRef\(false\)/);
  assert.match(form, /if \(enCurso\.current \|\| ocupado \|\| exito \|\| \(!pendiente && \(!puedeCargar \|\| actualizando\)\)\) return;\s*enCurso\.current = true/);
  assert.match(form, /let cargaPendiente = pendiente;\s*if \(!cargaPendiente\)/);
  assert.match(form, /setPendiente\(cargaPendiente\)/);
  assert.match(form, /idCarga: cargaPendiente\.idCarga/);
  assert.match(form, /finally \{\s*enCurso\.current = false/);
  assert.match(form, /disabled=\{ocupado \|\| exito \|\| \(!pendiente && \(!puedeCargar \|\| actualizando \|\| !cuentaValida\)\)\}/);
  assert.match(page, /actualizando=\{cargando\|\|!!error\}/);
  assert.match(page, /\{datos&&<>/);
  assert.match(page, /actualizando=\{cargando\|\|!!error\}/);
});

test('Payment form offers only destinations with outstanding balance and preserves rejected destination', () => {
  const form = read('../src/components/portal/RegistrarPagoForm.tsx');
  assert.match(form, /siguienteCuota\(operacion\?\.cuotas/);
  assert.match(form, /reintento \? destinoSolicitado/);
  assert.match(form, /destinoSolicitado === 'CUOTA' && !cuotasDisponibles\.length && tieneInicial \? 'INICIAL'/);
  assert.match(form, /destinoSolicitado === 'INICIAL' && !tieneInicial && cuotasDisponibles\.length \? 'CUOTA'/);
  assert.match(form, /value="CUOTA" disabled=\{!cuotasDisponibles\.length\}/);
  assert.match(form, /value="INICIAL" disabled=\{!tieneInicial\}/);
  assert.match(form, /disabled=\{!!reintento\}/);
});


test('Home distinguishes cash payments only on explicit server accreditation',()=>{
  const home=read('../src/pages/portal/Inicio.tsx');
  const sql=read('../../../database/migrations/221_portal_resumen_modalidad_contado_v1.sql');
  assert.match(home,/operacion\.modalidad==='CONTADO'/);
  assert.match(home,/operacion\.pago_contado_completo===true/);
  assert.match(home,/Pago completo/);
  assert.match(home,/Pago pendiente de validación/);
  assert.match(sql,/ep\.codigo='CONFIRMADO'/);
  assert.match(sql,/em\.codigo='CONFIRMADO'/);
  assert.match(sql,/coalesce\(co\.acreditado,0\)>=v\.precio_venta/);
  assert.match(sql,/cl\.id_persona=v_persona AND cl\.activo/);
  assert.match(sql,/REVOKE ALL ON FUNCTION public\.sp_portal_cliente_resumen_v1\(bigint\) FROM PUBLIC,anon,authenticated/);
});
test('Header searches private data exclusively through Core and exposes account logout',()=>{
  const header=read('../src/components/portal/PortalHeader.tsx');
  const home=read('../src/pages/portal/Inicio.tsx');
  const carousel=read('../src/components/portal/ProyectoCarousel.tsx');
  for(const endpoint of ['resumen','vouchers','documentos']) assert.ok(header.includes('/portal-cliente/'+endpoint));
  assert.match(header,/aria-label="Migaja de pan"/);
  assert.match(header,/clearPortalSession\(\)/);
  assert.doesNotMatch(header,/supabase\.rpc|service_role/);
  assert.match(home,/<ProyectoCarousel\/>/);
  assert.match(home,/<aside[\s\S]*<AlertasPanel\/>/);
  assert.match(carousel,/Imagen referencial del proyecto/);
});


test('Home displays only applicable positive KPIs and avoids redundant summary',()=>{
 const home=read('../src/pages/portal/Inicio.tsx');
 const kpi=read('../src/utils/indicadoresInicio.ts');
 assert.match(home,/indicadoresInicio\(datos\?\.operaciones/);
 for(const label of ['Lotes adquiridos','Contado acreditado','Financiamiento vigente','Deuda actual','Cuotas restantes'])assert.ok(kpi.includes(label));
 assert.match(kpi,/k\.value>0/);
 assert.match(kpi,/p\.saldoTotal/);
 assert.match(kpi,/p\.numeroCuotas-p\.cuotasPagadas/);
 assert.match(kpi,/o\.pago_contado_completo===true/);
 assert.doesNotMatch(home,/operaciones asociadas · consulta|Moneda: soles|Solo operaciones vinculadas a la cuenta autenticada/);
});

test('Header orders breadcrumb before search; carousel rotates with pause',()=>{
 const header=read('../src/components/portal/PortalHeader.tsx');
 const carousel=read('../src/components/portal/ProyectoCarousel.tsx');
 assert.ok(header.indexOf('aria-label="Migaja de pan"')<header.indexOf('aria-label="Buscador global del portal"'));
 assert.match(carousel,/setTimeout\([\s\S]*?,10000\)/);
 assert.match(carousel,/clearTimeout/);
 assert.match(carousel,/Pausar carrusel/);
});

test('Alerts use real event dates and bounded independently scrolling cards',()=>{
 const panel=read('../src/components/portal/AlertasPanel.tsx');
 const sql=read('../../../database/migrations/222_portal_alertas_fecha_evento_v1.sql');
 assert.match(panel,/fechaValida\(a\.fechaEvento\)/);
 assert.match(panel,/Sin fecha registrada/);
 assert.match(panel,/max-h-\[min\(64vh,520px\)\] overflow-y-auto overscroll-contain/);
 assert.match(panel,/line-clamp-2/);
 assert.match(panel,/aria-expanded/);
 assert.match(sql,/'fechaEvento',f\.fecha_evento/);
 assert.match(sql,/REVOKE ALL ON FUNCTION public\.sp_portal_cliente_alertas_v1\(bigint\) FROM PUBLIC,anon,authenticated/);
});


test('Purchase cards and global search link to the selected owned lot',()=>{
 const home=read('../src/pages/portal/Inicio.tsx');
 const lote=read('../src/pages/portal/MiLote.tsx');
 const selector=read('../src/utils/seleccionLote.ts');
 const header=read('../src/components/portal/PortalHeader.tsx');
 const retorno=read('../src/lib/portalReturnPath.ts');
 assert.match(home,/to=\{rutaMiLote\(operacion\.id_venta\)\}/);
 assert.match(home,/absolute inset-0 z-10/);
 assert.match(home,/to="\/portal\/cronograma" className="relative z-20/);
 assert.match(lote,/params\.get\('venta'\)/);
 assert.match(lote,/seleccionarOperacion\(operaciones,solicitada\)/);
 assert.match(lote,/next\.set\('venta',String\(id\)\)/);
 assert.match(lote,/La operación solicitada no está disponible en tu cuenta/);
 assert.match(selector,/operaciones\.find\(o=>String\(o\.idVenta\)===solicitada\)\?\?null/);
 assert.match(header,/to:rutaMiLote\(o\.id_venta\)/);
 assert.ok(retorno.includes("path==='/portal/lote'"));
});

test('Lot count includes pending linked purchases but excludes cancelled and keeps real financing scope',()=>{
 const kpi=read('../src/utils/indicadoresInicio.ts');
 assert.match(kpi,/\['PENDIENTE','CONFIRMADA','CONTRATADA','COMPLETADA'\]\.includes\(o\.estado_venta\)/);
 assert.match(kpi,/const adquiridas=vinculadas\.filter/);
 assert.match(kpi,/const lotes=vinculadas\.length/);
 assert.match(kpi,/const pendientes=vinculadas\.length-adquiridas\.length/);
 assert.match(kpi,/const planes=adquiridas\.flatMap/);
 assert.match(kpi,/const contado=adquiridas\.filter/);
 assert.match(kpi,/detalle:detalleLotes/);
});


test('My lot uses concise labels, lot-only selectors and signature date without changing contracts',()=>{
 const lote=read('../src/pages/portal/MiLote.tsx');
 assert.match(lote,/description="Detalles de las operaciones vinculadas"/);
 assert.doesNotMatch(lote,/Acceso privado\. Los contratos|>Actualizar</);
 assert.match(lote,/x\.lote\.manzana\?\?x\.lote\.codigoManzana/);
 assert.match(lote,/Lote \{x\.lote\.numero\}/);
 assert.doesNotMatch(lote,/\{x\.codigoVenta\} · \{x\.lote\.codigo\}/);
 assert.match(lote,/aria-pressed=\{x\.idVenta===actual\?\.idVenta\}/);
 assert.match(lote,/description="Estados y Fechas del expediente"/);
 assert.match(lote,/Fecha de firma/);
 assert.doesNotMatch(lote,/Fecha de emisión|Inicio de vigencia|Fin de vigencia|Las fechas del proyecto son estimaciones registradas/);
 assert.match(lote,/firmadoVigente=tieneFirma&&c\.estado==='VIGENTE'/);
 assert.match(lote,/Los documentos de este contrato aún no están disponibles en el portal/);
 assert.match(lote,/<VisorPlanoLote idProyecto=\{actual\.proyecto\.idProyecto\}/);
});


test('Project viewer uses own project endpoint, geometry by lot code and no injected SVG',()=>{
 const v=read('../src/components/portal/VisorPlanoLote.tsx');
 const sql=read('../../../database/migrations/224_portal_plano_referencial_v1.sql');
 assert.match(v,/portalCoreGet<Plano>\('\/portal-cliente\/proyectos\/'/);
 assert.match(v,/e\.codigoLote===lote\.codigo/);
 assert.match(v,/figuras\.length===1/);
 assert.match(v,/no reemplaza el plano oficial firmado/);
 assert.doesNotMatch(v,/dangerouslySetInnerHTML|supabase\.rpc/);
 assert.match(sql,/sp_portal_cliente_lotes_contratos_v1\(p_actor\)/);
 assert.match(sql,/idProyecto'\)::bigint=p_proyecto/);
 assert.match(sql,/REVOKE ALL ON FUNCTION public\.sp_portal_cliente_plano_v1/);
});
test('Publication requires scoped permission, verified PDF and auditable action',()=>{
 const sql=read('../../../database/migrations/223_portal_publicacion_documental_v1.sql');
 assert.match(sql,/sales\.contract_scope_all/);
 assert.match(sql,/sales\.edit/);
 assert.match(sql,/sp_crm_listar_anexos_contrato_v1\(p_actor,p_contrato\)/);
 assert.match(sql,/c\.fecha_firma IS NOT NULL/);
 assert.match(sql,/o\.archived_at IS NULL/);
 assert.match(sql,/FOR UPDATE/);
 assert.match(sql,/INSERT INTO public\.ven_publicacion_portal_auditoria/);
 assert.match(sql,/ENABLE ROW LEVEL SECURITY/);
 assert.match(sql,/REVOKE ALL ON FUNCTION public\.sp_crm_publicar_documento_portal_v1/);
});


test('Lot diagram displays registered dimensions around the geometry with illustrative orientation',()=>{
 const visor=read('../src/components/portal/VisorPlanoLote.tsx');
 assert.match(visor,/Esquema de medidas · orientación ilustrativa/);
 for(const campo of ['fondoM','frenteM','lateralIzquierdoM','lateralDerechoM'])assert.ok(visor.includes('metros(lote.'+campo+')'));
 assert.match(visor,/n==null\?'No registrado'/);
 assert.match(visor,/Geometría registrada de /);
 assert.doesNotMatch(visor,/Medidas del expediente; no se calculan/);
});

test('My lot does not reload the dossier on window focus and keeps an explicit error retry',()=>{
 const lote=read('../src/pages/portal/MiLote.tsx');
 assert.doesNotMatch(lote,/addEventListener\(['"]focus|location\.reload/);
 assert.match(lote,/return\(\)=>controller\.abort\(\)/);
 assert.match(lote,/onClick=\{\(\)=>setVersion\(v=>v\+1\)\}/);
 assert.match(lote,/seleccionarOperacion\(operaciones,solicitada\)/);
});

test('Desktop sidebar collapses with persisted width and accessible icon navigation, mobile stays expanded',()=>{
 const sidebar=read('../src/components/portal/PortalSidebar.tsx');
 const layout=read('../src/components/portal/PortalLayout.tsx');
 const logo=read('../src/components/Logo.tsx');
 assert.match(sidebar,/aria-label=\{collapsed\?'Expandir menú':'Contraer menú'\}/);
 assert.match(sidebar,/aria-label=\{label\}/);
 assert.match(sidebar,/!collapsed&&<span/);
 assert.match(sidebar,/PanelLeftOpenIcon/);
 assert.match(sidebar,/PanelLeftCloseIcon/);
 assert.match(layout,/localStorage\.getItem\('portal\.sidebar\.collapsed'\)/);
 assert.match(layout,/localStorage\.setItem\('portal\.sidebar\.collapsed'/);
 assert.match(layout,/collapsed\?'w-\[76px\]':'w-\[264px\]'/);
 assert.match(layout,/<PortalSidebar onNavigate=\{\(\) => setMenuOpen\(false\)\} \/>/);
 assert.match(logo,/!compact&&/);
});


test('Schedule uses private confirmed balances and stable background refresh',()=>{
 const c=read('../src/pages/portal/Cronograma.tsx');
 const u=read('../src/utils/cronogramaReal.ts');
 const sql=read('../../../database/migrations/225_portal_cronograma_estado_financiero_v1.sql');
 assert.match(c,/Información contractual y aplicaciones confirmadas\."/);
 assert.doesNotMatch(c,/Consulta privada ·|Cuotas parciales|Inicial por conciliar|Vencen en 7 días/);
 assert.match(c,/Inicial Conciliada/);
 assert.match(c,/Reserva acreditada/);
 assert.match(c,/Pago sin Saldo Pendiente/);
 assert.match(c,/setInterval\(actualizar,30000\)/);
 assert.doesNotMatch(c,/addEventListener\('focus'/);
 assert.match(c,/mostrarInicial/);
 assert.match(u,/pagoContadoCompleto===true&&saldo===0/);
 assert.match(u,/cuotas\.every\(c=>c\.estadoCalculado==='PAGADA'/);
 assert.match(sql,/sp_portal_cliente_resumen_v1\(p_actor\)/);
 assert.match(sql,/ep\.codigo='COMPLETADO'/);
 assert.match(sql,/fn_fin_saldo_cuota_confirmado_v1/);
 assert.match(sql,/ep\.codigo='CONFIRMADO'/);
 assert.match(sql,/REVOKE ALL ON FUNCTION public\.sp_portal_cliente_cronograma_v1/);
});

test('pagos usa acciones directas, historial filtrable y rechazos accionables',()=>{const page=read('../src/pages/portal/Pagos.tsx');const s=read('../src/components/portal/SelectorNuevoPago.tsx');assert.match(s,/onClick=\{\(\)=>cambiarTipo\(id\)\}/);assert.doesNotMatch(s,/name="tipo-pago"/);assert.match(page,/rechazosAccionables/);assert.match(page,/marcarAlertas/);assert.match(page,/setInterval/);assert.doesNotMatch(page,/Acceso privado · Compras vinculadas/);});

test('payment detail uses automatic quota amount and compatible receiver account',()=>{const f=read('../src/components/portal/RegistrarPagoForm.tsx');const page=read('../src/pages/portal/Pagos.tsx');const cuentas=read('../src/components/portal/CuentasParaPago.tsx');assert.match(f,/destinoFinal==='CUOTA'\?saldo\.toFixed\(2\):monto/);assert.match(f,/idCuenta:cuentaElegida\.idCuenta/);assert.match(f,/if \(!cuentaValida\)/);assert.match(cuentas,/navigator\.clipboard\.writeText\(valor\)/);assert.match(cuentas,/c\.metodos\.includes\(Number\(metodo\)\)/);assert.match(page,/!registrando&&<section ref=\{historial\}/);assert.match(page,/onPasoCambio=\{setRegistrando\}/);});

test('cash uses optional evidence and explicit completion modal',()=>{const f=read('../src/components/portal/RegistrarPagoForm.tsx');const page=read('../src/pages/portal/Pagos.tsx');assert.match(f,/required=\{!pendiente&&!efectivo\}/);assert.match(f,/numeroOperacion: efectivo\?null/);assert.match(f,/crearDeclaracionEfectivo/);assert.match(page,/<ModalPagoRecibido/);});

test('new payment awaits refreshed history and exit clears purchase filter',()=>{const page=read('../src/pages/portal/Pagos.tsx');assert.match(page,/!comprobantes\.some\(v=>v\.idVoucher===recibido\.idVoucher\)/);assert.match(page,/setVenta\('TODAS'\);setFiltro\('TODOS'\);setDetalle\(recibido\.idVoucher\)/);});

test('payment sequence and account copy feedback are explicit',()=>{const f=read('../src/components/portal/RegistrarPagoForm.tsx');const a=read('../src/components/portal/CuentasParaPago.tsx');const p=read('../src/components/portal/PagoCapitalForm.tsx');assert.match(f,/modalidadCuota\(siguiente/);assert.match(f,/fechaDMY\(cuota.fechaVencimiento\)/);assert.match(a,/setTimeout\(\(\)=>setCopiado\(false\),2200\)/);assert.match(a,/\['Yape','Plin'\]/);assert.match(p,/!enRevision.has\(c.idCuota\)/);});

test('refresh never changes the target of a payment and capital reference is consecutive',()=>{const f=read('../src/components/portal/RegistrarPagoForm.tsx');const p=read('../src/components/portal/PagoCapitalForm.tsx');assert.match(f,/reintento \|\| cuotaElegida \? null/);assert.match(f,/no se reasignará tu comprobante automáticamente/);assert.match(p,/futuras\[i-1\]\.numero\+1/);});

test('future regular payment offers a direct advance action without showing zero amount form',()=>{const f=read('../src/components/portal/RegistrarPagoForm.tsx');const s=read('../src/components/portal/SelectorNuevoPago.tsx');assert.match(f,/tipoPago==='CUOTA'&&!reintento&&siguiente&&modoCuota==='ADELANTO'&&!ocupado&&!pendiente&&!exito/);assert.match(f,/El pago de su cuota se habilita una semana antes de su fecha de corte\./);assert.match(f,/onClick=\{onAdelantarCuota\}>Adelantar cuota/);assert.match(f,/formatCurrency\(siguiente.saldo\)/);assert.match(s,/onAdelantarCuota=\{\(\)=>\{if\(!bloqueo&&!actualizando\)cambiarTipo\('ADELANTO'\)\}\}/);assert.match(s,/normal&&!regularFuturo&&<CuentasParaPago/);});
test('contract verification message is clear to the customer',()=>{const p=read('../src/components/portal/PagoCapitalForm.tsx');assert.match(p,/Esta simulación no está disponible temporalmente mientras se validan las condiciones de su financiamiento\./);assert.match(p,/datos\.habilitado/);});

test('cronograma muestra revision sin descontar el saldo ni confundir estados historicos',()=>{const c=read('../src/pages/portal/Cronograma.tsx');const u=read('../src/utils/cronogramaReal.ts');assert.match(c,/if\(cuota\.enRevision\)/);assert.match(c,/Cuotas en revisión/);assert.match(c,/valor: 'EN_REVISION'/);assert.match(u,/filtro==='EN_REVISION'\?!!c\.enRevision/);assert.doesNotMatch(c,/Estado histórico distinto/);});

test('Documentos filtra por operaciones autorizadas incluso sin publicaciones y conserva enlaces firmados',()=>{
 const docs=read('../src/pages/portal/Documentos.tsx');
 assert.match(docs,/portalCoreGet<PortalLotesContratosResponse>\('\/portal-cliente\/lotes-contratos'/);
 assert.match(docs,/seleccionarOperacion\(operaciones,venta\)/);
 assert.match(docs,/d\.idVenta===actual\.idVenta/);
 assert.match(docs,/operaciones\.map\(x=>/);
 assert.match(docs,/setFiltro\('TODOS'\)/);
 assert.match(docs,/Este lote aún no tiene documentos publicados/);
 assert.doesNotMatch(docs,/Documentación de amortizaciones|PDF publicados y verificados en Storage privado|>Actualizar</);
 assert.match(docs,/url-firmada/);
 assert.match(docs,/validarEnlace\(enlace\)/);
});
