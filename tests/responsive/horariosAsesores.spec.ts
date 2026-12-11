import { expect, test } from '@playwright/test';
import { origins, prepareContext } from './fixtures';

test('horario global AM/PM, cálculo, excepciones y payload MFA sin operaciones reales',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  const user={idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','advisors.view','advisors.labor_configure','advisors.commercial_configure']};
  localStorage.setItem('monolithe_user',JSON.stringify(user));
 });
 const asesores=[1,2].map(id=>({id,nombre:'Asesor de prueba '+id,codigo:'ASE-00'+id,condicionDesde:'2020-01-01',idCondicion:id,horario:'Tiempo completo',jornadas:[]}));
 const payloads:unknown[]=[];
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/rrhh-asistencia'),route=>route.fulfill({json:{trabajadores:asesores,registros:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/control'),route=>route.fulfill({json:{sedes:[],marcaciones:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),route=>{
  payloads.push(route.request().postDataJSON());
  return route.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Asesores',expiraEn:300,reenviarEn:60}});
 });
 await page.goto(origins.backoffice+'/control-asistencia?tab=horarios');
 await page.getByRole('button',{name:'Configurar horario general',exact:true}).click();
 const pick=(label:string,part:string)=>page.getByLabel(label+' '+part,{exact:true});
 await expect(page.getByText('Por completar',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('8');
 await pick('Hora de entrada','minutos').selectOption('30');
 await pick('Hora de entrada','AM o PM').selectOption('AM');
 await pick('Hora de salida','horas').selectOption('5');
 await pick('Hora de salida','minutos').selectOption('30');
 await pick('Hora de salida','AM o PM').selectOption('AM');
 await expect(page.getByRole('button',{name:'Aplicar a días laborables'})).toBeDisabled();
 await pick('Hora de salida','AM o PM').selectOption('PM');
 await page.getByLabel('Descanso no laborado (min)',{exact:true}).fill('60');
 await page.getByRole('button',{name:'Lunes a sábado',exact:true}).click();
 await expect(page.getByText('48 h 0 min',{exact:true})).toBeVisible();
 await expect(pick('Sábado salida','AM o PM')).toHaveValue('PM');
 await pick('Lunes entrada','horas').selectOption('9');
 await expect(page.getByText('47 h 0 min',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('7');
 await expect(pick('Lunes entrada','horas')).toHaveValue('9');
 await expect(pick('Martes entrada','horas')).toHaveValue('7');
 await expect(page.getByText('La jornada supera el máximo de 48 horas semanales.',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('8');
 await page.getByRole('button',{name:'Aplicar a días laborables',exact:true}).click();
 await expect(page.getByText('48 h 0 min',{exact:true})).toBeVisible();
 await page.getByLabel('Divisor diario de sueldo autorizado',{exact:true}).fill('30');
 await page.getByLabel('Motivo / sustento',{exact:true}).fill('Configuración semanal de prueba automatizada');
 await page.getByRole('button',{name:'Aplicar a 2 trabajadores con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_JORNADA',datos:{idsTrabajadores:[1,2],minutos:[480,480,480,480,480,480,0],entradas:[510,510,510,510,510,510,-1],salidas:[1050,1050,1050,1050,1050,1050,-1],pausas:[60,60,60,60,60,60,0],divisor:30}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
});

test('reapertura de horarios guardados y QR de terminal autorizado sin GPS administrativo',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','advisors.view','advisors.labor_configure','advisors.commercial_configure']}));
  localStorage.setItem('monolithe_asistencia_terminal_v1:10','b'.repeat(64));
  Object.defineProperty(navigator,'geolocation',{configurable:true,value:{watchPosition(){throw new Error('El terminal no debe solicitar GPS');}}});
 });
 const j={id:10,desde:'2020-01-01',idCondicion:1,origen:'GLOBAL',divisor:30,motivo:'Horario inicial',responsable:'Gerencia',minutos:[480,480,480,480,480,480,0],entradas:[510,510,510,510,510,510,-1],salidas:[1050,1050,1050,1050,1050,1050,-1],pausas:[60,60,60,60,60,60,0]};
 const asesores=[{id:1,nombre:'Asesor uno',codigo:'ASE-001',condicionDesde:'2020-01-01',idCondicion:1,horario:'Tiempo completo',jornadas:[j]},{id:2,nombre:'Asesor dos',codigo:'ASE-002',condicionDesde:'2020-01-01',idCondicion:2,horario:'Medio tiempo',jornadas:[{...j,id:20,idCondicion:2,origen:'INDIVIDUAL',minutos:[240,240,240,240,240,0,0],entradas:[840,840,840,840,840,-1,-1],salidas:[1080,1080,1080,1080,1080,-1,-1],pausas:[0,0,0,0,0,0,0]}]}];
 const sedes=[{id:1,nombre:'Sede de prueba',lat:-6.79,lon:-79.84,radio:80,precision_max:35,activa:true},{id:2,nombre:'Otra oficina',lat:-6.80,lon:-79.85,radio:65,precision_max:25,activa:true}];
 const requests:unknown[]=[];
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/rrhh-asistencia'),route=>route.fulfill({json:{trabajadores:asesores,registros:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/control'),route=>route.fulfill({json:{sedes,marcaciones:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/terminales'),route=>route.fulfill({json:{terminales:[{id:10,idSede:1,nombre:'Recepción',activo:true,creado:'2020-01-01',revocadoEn:null,ultimaEmision:null}],asesores:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/qr-terminal'),route=>{requests.push(route.request().postDataJSON());return route.fulfill({json:{codigo:'a'.repeat(64),vence:new Date(Date.now()+30000).toISOString(),sede:'Sede de prueba'}});});
 await page.goto(origins.backoffice+'/control-asistencia?tab=horarios');
 await page.getByRole('button',{name:'Configurar horario general',exact:true}).click();
 await expect(page.getByText('Horario guardado cargado',{exact:true})).toBeVisible();
 await expect(page.getByLabel('Hora de entrada horas',{exact:true})).toHaveValue('8');
 await expect(page.getByLabel('Hora de entrada minutos',{exact:true})).toHaveValue('30');
 await expect(page.getByLabel('Hora de salida AM o PM',{exact:true})).toHaveValue('PM');
 await expect(page.getByText('48 h 0 min',{exact:true})).toBeVisible();
 await expect(page.getByLabel('Divisor diario de sueldo autorizado',{exact:true})).toHaveValue('30');
 await page.getByRole('button',{name:'Cancelar',exact:true}).click();
 await page.getByRole('button',{name:/Asesor dos/}).click();
 await page.getByRole('button',{name:'Personalizar horario',exact:true}).click();
 await expect(page.getByLabel('Hora de entrada horas',{exact:true})).toHaveValue('2');
 await expect(page.getByLabel('Hora de entrada AM o PM',{exact:true})).toHaveValue('PM');
 await expect(page.getByText('20 h 0 min',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Cancelar',exact:true}).click();
 await page.getByRole('button',{name:'Nueva sede',exact:true}).click();
 await expect(page.getByRole('link',{name:'Buscar en Google Maps'})).toBeVisible();
 await expect(page.getByRole('button',{name:'Usar ubicación actual'})).toHaveCount(0);
 await page.getByRole('button',{name:'Cancelar',exact:true}).click();
 await expect(page.getByRole('button',{name:'Iniciar pantalla QR',exact:true})).toHaveCount(0);
 await page.getByRole('link',{name:'Ir a Control de asistencia',exact:true}).click();
 await expect(page).toHaveURL(/\/control-asistencia$/);
 await expect(page.getByRole('heading',{name:'Control de asistencia',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'Nueva sede',exact:true})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'Autorizar este terminal',exact:true})).toHaveCount(0);
 await page.getByLabel('Sede',{exact:true}).selectOption('2');
 await expect(page.getByRole('button',{name:'Iniciar pantalla QR',exact:true})).toBeDisabled();
 await expect(page.getByRole('status').filter({hasText:'Este navegador no está autorizado para esta sede en el dominio actual.'})).toBeVisible();
 await page.getByLabel('Sede',{exact:true}).selectOption('1');
 await expect(page.getByRole('button',{name:'Iniciar pantalla QR',exact:true})).toBeEnabled();
 await page.getByRole('button',{name:'Iniciar pantalla QR',exact:true}).click();
 await expect(page.getByRole('img',{name:'QR temporal de asistencia'})).toBeVisible();
 expect(requests).toEqual([{idTerminal:10,credencial:'b'.repeat(64)}]);
 await page.getByRole('button',{name:'Ampliar pantalla QR',exact:true}).click();
 await expect(page.getByRole('button',{name:'Salir de pantalla ampliada',exact:true})).toBeVisible();
 await page.keyboard.press('Escape');
 await page.getByRole('button',{name:'Detener pantalla QR',exact:true}).click();
 await expect(page.getByRole('img',{name:'QR temporal de asistencia'})).toHaveCount(0);
});

test('condiciones económicas: sueldos en Trabajadores y tasas comerciales en Asesores',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','hr.view','hr.edit','advisors.view','advisors.conditions_view','advisors.commercial_configure','advisors.labor_configure']}));});
 const asesores=Array.from({length:8},(_,i)=>({id:i+1,codigo:'ASE-00'+(i+1),nombre:i===7?'María Fernández':'Asesor prueba '+(i+1),tipo:i===7?'EXTERNO':'INTERNO',operativo:true,externoRegistrado:i===7,horarioActual:null,laborales:[],comerciales:[]}));
 const rows=[{idTrabajador:20,idAsesor:1,tipoAsesor:'INTERNO',codigo:'QA-20',nombre:'Asesor prueba 1',cargo:'ASESOR_INMOBILIARIO',vinculo:'PLANILLA',idHorario:1,contratoVigente:true,otroTrabajador:true,historial:[{id:1,desde:'2020-01-01',modalidad:'SUELDO_FIJO',monto:1300,moneda:'PEN',idHorario:1,motivo:'Condición única de prueba',responsable:'Gerencia'}]}];
 await page.route(url=>url.pathname.endsWith('/trabajadores/contratos/resumen'),route=>route.fulfill({json:[]}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones'),route=>route.fulfill({json:rows}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos'),route=>route.fulfill({json:{motorHabilitado:true,politicas:[],horarios:[],monedas:[],asesores}}));
 await page.goto(origins.backoffice+'/asesores?tab=condiciones');
 await expect(page).toHaveURL(/asesores\?tab=condiciones/);
 await expect(page.getByRole('heading',{name:'Condiciones económicas Asesores',exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'Registrar externo',exact:true})).toHaveCount(0);
 await expect(page.getByLabel('ID de persona existente',{exact:true})).toHaveCount(0);
 await expect(page.getByRole('heading',{name:'Condiciones económicas del personal',exact:true})).toHaveCount(0);
 await expect(page.getByText('8 de 8 asesores',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Siguiente',exact:true}).click();
 await expect(page.getByRole('button',{name:/María Fernández/})).toBeVisible();
 await page.getByRole('searchbox',{name:'Buscar asesor'}).fill('maria fernandez');
 await expect(page.getByText('1 de 8 asesores',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:/María Fernández/}).click();
 await expect(page.getByRole('button',{name:'Nueva versión de comisión externa',exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Limpiar filtros',exact:true}).click();
 await page.getByRole('button',{name:/ASE-002/}).click();
 await expect(page.getByText(/Historial de solo lectura/)).toBeVisible();
 await expect(page.getByRole('button',{name:'Nueva condición económica',exact:true})).toHaveCount(0);
 await page.goto(origins.backoffice+'/trabajadores?tab=remuneraciones');
 await expect(page.getByRole('heading',{name:'Condiciones económicas del personal',exact:true})).toBeVisible();
 await expect(page.getByRole('heading',{name:'Política general de comisiones',exact:true})).toHaveCount(0);
 await expect(page.getByText('Asesor prueba 1',{exact:true})).toHaveCount(1);
 await page.goto(origins.backoffice+'/asesores?tab=incidencias');
 await expect(page).toHaveURL(/trabajadores\?tab=incidencias/);
 await expect(page.getByRole('heading',{name:'Incidencias laborales',exact:true})).toBeVisible();
});
test('anulaciones: comisión pagada conservada, historial y conciliación sin recuperación ordinaria',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','advisors.view','advisors.approve','advisors.commercial_configure']}));});
 const comision={id_comision:10,codigo_comision:'COM-CONSERVADA',codigo_venta:'VEN-TEST',lote_codigo:'L-01',id_lote:1,id_proyecto:1,proyecto_nombre:'Proyecto de prueba',asesor_nombre:'Asesor prueba',modalidad:'Contado',precio_venta:15000,porcentaje_comision:4,monto_comision:600,estado_comision:'Pagada',contrato_codigo:'CTR-TEST',contrato_estado:'Firmado',fecha_generacion:'2026-01-01',fecha_aprobacion:'2026-01-02',participacion:100,moneda:'PEN',origen:'MOTOR',bloqueada:false,id_solicitud_anulacion:100};
 const pendiente={...comision,id_comision:11,codigo_comision:'COM-CONCILIAR',estado_comision:'Pendiente',bloqueada:true,id_solicitud_anulacion:101,estado_recuperacion:'REQUIERE_CONCILIACION'};
 const operaciones:string[]=[];
 page.on('request',request=>{const p=new URL(request.url()).pathname;if(/\/recuperaciones(?:\/|$)/.test(p)||(/\/mfa\/iniciar$|\/comisiones\/\d+\/aprobar$/.test(p)&&request.method()!=='GET'))operaciones.push(request.method()+' '+p);});
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/resumen'),route=>route.fulfill({json:{asesores:[],comisiones:[comision,pendiente],descuentosPendientes:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/reportes'),route=>route.fulfill({json:{desde:'2026-01-01',hasta:'2026-01-31',corte:'2026-01-31',laboral:false,comercial:true,financiero:false,asesores:[],ventas:[],comisiones:[],condiciones:[],externas:[],asistencias:[],incidenciasLaborales:[],bonos:[],liquidaciones:[],recuperaciones:[{id:1,estado:'RECUPERACION_AUTORIZADA'}],pagos:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/comisiones/10/anulaciones'),route=>route.fulfill({json:[{id:1,idSolicitud:100,evento:'COMISION_CONSERVADA',estadoPrevio:'Pagada',responsable:'Gerencia',fecha:'2026-01-03T12:00:00Z'}]}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/comisiones/11/anulaciones'),route=>route.fulfill({json:[{id:2,idSolicitud:101,evento:'REVISION_DESEMBOLSO',estadoPrevio:'Pendiente',responsable:'Finanzas',fecha:'2026-01-03T12:00:00Z'}]}));
 await page.goto(origins.backoffice+'/asesores?tab=recuperaciones');
 await expect(page.getByRole('tab',{name:'Reportes de asesoría comercial',exact:true})).toHaveAttribute('aria-selected','true');
 await expect(page.getByRole('heading',{name:'Registros del expediente',exact:true})).toBeVisible();
 await expect(page.getByRole('tab',{name:/recuperaciones/i})).toHaveCount(0);
 await expect(page.getByRole('button',{name:/recuperaciones/i})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'Evaluar recuperación',exact:true})).toHaveCount(0);
 await page.getByRole('tab',{name:/Comisiones por venta/}).click();
 await page.getByRole('button',{name:'Ver comisión COM-CONSERVADA',exact:true}).click();
 const pagada=page.getByRole('dialog',{name:'Comisión COM-CONSERVADA',exact:true});
 await expect(pagada.getByText('Pagada',{exact:true})).toBeVisible();
 await expect(pagada.getByRole('button',{name:'Aprobar con MFA',exact:true})).toHaveCount(0);
 await pagada.getByRole('button',{name:'Ver historial',exact:true}).click();
 await expect(pagada.getByRole('heading',{name:'Historial de anulación de comisión',exact:true})).toBeVisible();
 await expect(pagada.getByText('Comisión pagada conservada',{exact:true})).toBeVisible();
 await expect(pagada.getByRole('button',{name:'Evaluar recuperación',exact:true})).toHaveCount(0);
 await pagada.getByRole('button',{name:'Ocultar historial',exact:true}).click();
 await pagada.getByRole('button',{name:'Cerrar',exact:true}).last().click();
 await page.getByRole('button',{name:'Ver comisión COM-CONCILIAR',exact:true}).click();
 const conciliacion=page.getByRole('dialog',{name:'Comisión COM-CONCILIAR',exact:true});
 await expect(conciliacion.getByText(/Bloqueada por solicitud de anulación #101/)).toBeVisible();
 await expect(conciliacion.getByRole('button',{name:'Aprobar con MFA',exact:true})).toHaveCount(0);
 await conciliacion.getByRole('button',{name:'Ver historial',exact:true}).click();
 await expect(conciliacion.getByText('Revisión de desembolso',{exact:true})).toBeVisible();
 await expect(conciliacion.getByRole('button',{name:'Evaluar recuperación',exact:true})).toHaveCount(0);
 expect(operaciones).toEqual([]);
});


test('dashboard asesor: datos del servidor, filtros y actualización sin valores de demostración',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:7,usuario:'00000007',nombreMostrar:'Asesor de prueba',iniciales:'AP',requiereCambioPassword:false,autoridades:['ROLE_ASESOR','dashboard.view','sales.view','projects.view']}));
 });
 let count=2;let failure=0;const queries:URL[]=[];
 await page.route(u=>u.pathname.endsWith('/crm/operaciones'),r=>r.fulfill({json:{items:[],total:0}}));
 await page.route(u=>u.pathname.endsWith('/dashboard/comercial'),r=>{
  queries.push(new URL(r.request().url()));
  return failure?r.fulfill({status:failure,json:{message:'No disponible'}}):r.fulfill({json:{ventasDisponibles:true,comisionesDisponibles:true,ventas:[{moneda:'PEN',cantidad:count,importe:count*25000}],comisiones:[],situaciones:[]}});
 });
 await page.goto(origins.backoffice+'/');
 const card=page.locator('article').filter({has:page.getByText('Mis ventas formalizadas',{exact:true})});
 await expect(card).toContainText('2');
 expect(queries.at(-1)?.searchParams.get('rol')).toBe('ASESOR');
 expect(queries.at(-1)?.searchParams.has('actor')).toBe(false);
 await page.getByLabel('Proyecto inmobiliario').selectOption('1');
 await expect.poll(()=>queries.at(-1)?.searchParams.get('idProyecto')).toBe('1');
 await expect(card).toBeVisible();
 await page.getByRole('button',{name:'Hoy',exact:true}).click();
 await expect.poll(()=>{const q=queries.at(-1)?.searchParams;return q?Date.parse(q.get('hastaExclusivo')??'')-Date.parse(q.get('desde')??''):0;}).toBe(86400000);
 await expect(card).toBeVisible();
 count=3;await page.getByRole('button',{name:'Actualizar',exact:true}).click();
 await expect(card).toContainText('3');
 failure=503;await page.getByRole('button',{name:'Actualizar',exact:true}).click();
 await expect(page.getByText('No se pudo consultar esta sección. Intenta actualizar.').first()).toBeVisible();
 await expect(card).toHaveCount(0);
 failure=403;await page.getByRole('button',{name:'Actualizar',exact:true}).click();
 await expect(page.getByRole('heading',{name:'Mis operaciones comerciales',exact:true})).toBeVisible();
 await expect(page.getByRole('heading',{name:'Resultados económicos comerciales',exact:true})).toHaveCount(0);
 await expect(page.getByText('No se pudo consultar esta sección. Intenta actualizar.')).toHaveCount(0);
 failure=0;await page.getByRole('button',{name:'Actualizar',exact:true}).click();
 await expect(card).toContainText('3');
});

test('dashboard RRHH: conserva información laboral y no solicita resultados comerciales',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'RRHH de prueba',iniciales:'RH',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','advisors.view','advisors.labor_configure','hr.view']}));
 });
 let commercialRequests=0;
 await page.route(u=>u.pathname.endsWith('/dashboard/comercial'),r=>{commercialRequests++;return r.fulfill({status:403,json:{message:'Sin autorización'}});});
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/reportes'),r=>r.fulfill({json:{desde:'2026-12-01',hasta:'2026-12-10',corte:'2026-12-10',laboral:true,comercial:false,financiero:false,asesores:[],ventas:[],comisiones:[],condiciones:[],externas:[],asistencias:[],incidenciasLaborales:[],bonos:[],liquidaciones:[],recuperaciones:[],pagos:[]}}));
 await page.goto(origins.backoffice+'/');
 await expect(page.getByRole('heading',{name:'Asesores y comisiones',exact:true})).toBeVisible();
 await expect(page.getByRole('heading',{name:'Equipo humano',exact:true})).toBeVisible();
 await expect(page.getByRole('heading',{name:'Resultados económicos comerciales',exact:true})).toHaveCount(0);
 await expect(page.getByText('No se pudo consultar esta sección. Intenta actualizar.')).toHaveCount(0);
 expect(commercialRequests).toBe(0);
});


test('RRHH: regularización económica, filtros, historial y confirmación MFA sin guardar datos reales',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'RRHH de prueba',iniciales:'RH',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.view','hr.edit','advisors.labor_configure','advisors.conditions_view']}));
 });
 const rows=[
  {idTrabajador:21,codigo:'QA-21',nombre:'Márketing de prueba',cargo:'MARKETING',vinculo:'PLANILLA',idHorario:null,contratoVigente:true,otroTrabajador:true,historial:[]},
  {idTrabajador:22,codigo:'QA-22',nombre:'Asesor histórico',cargo:'ASESOR_INMOBILIARIO',vinculo:'PLANILLA',idHorario:1,contratoVigente:true,otroTrabajador:true,historial:[{id:90,desde:'2020-01-01',modalidad:'GENERAL',monto:1500,moneda:'PEN',idHorario:1,motivo:'Condición histórica de prueba',responsable:'Gerencia de prueba'}]}
 ];
 const payloads:unknown[]=[];let writes=0;
 await page.route(url=>url.pathname.endsWith('/trabajadores/contratos/resumen'),route=>route.fulfill({json:[]}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones'),route=>{
  if(route.request().method()!=='GET'){writes++;return route.fulfill({status:400,json:{message:'Escritura bloqueada en la prueba'}});}
  return route.fulfill({json:rows});
 });
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),route=>{
  payloads.push(route.request().postDataJSON());
  return route.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Remuneraciones',expiraEn:300,reenviarEn:60}});
 });
 await page.goto(origins.backoffice+'/trabajadores?tab=remuneraciones');
 await expect(page.getByRole('heading',{name:'Condiciones económicas del personal',exact:true})).toBeVisible();
 await expect(page.getByText('Márketing de prueba',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Ver condición',exact:true}).click();
 await expect(page.getByText('Condición histórica de prueba',{exact:true})).toBeVisible();
 await expect(page.getByText(/La condición comercial histórica se conserva/)).toBeVisible();
 await expect(page.getByRole('button',{name:'Confirmar con MFA',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'Cerrar',exact:true}).click();
 await page.getByLabel('Estado económico',{exact:true}).selectOption('PENDIENTES');
 await expect(page.getByText('Asesor histórico',{exact:true})).toHaveCount(0);
 await page.getByLabel('Buscar trabajador',{exact:true}).fill('marketing');
 await expect(page.getByText('Márketing de prueba',{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Regularizar',exact:true}).click();
 await expect(page.getByRole('heading',{name:'Registrar condición inicial',exact:true})).toBeVisible();
 await expect(page.getByLabel('Vigente desde',{exact:true})).toBeDisabled();
 await page.getByLabel('Tipo de horario',{exact:true}).selectOption('1');
 await expect(page.locator('#remuneracion-inicial')).toHaveValue('');
 await page.locator('#remuneracion-inicial').fill('1600.00');
 await page.getByLabel('Entrada horas',{exact:true}).selectOption('8');
 await page.getByLabel('Entrada minutos',{exact:true}).selectOption('30');
 await page.getByLabel('Entrada AM o PM',{exact:true}).selectOption('AM');
 await page.getByLabel('Salida horas',{exact:true}).selectOption('5');
 await page.getByLabel('Salida minutos',{exact:true}).selectOption('30');
 await page.getByLabel('Salida AM o PM',{exact:true}).selectOption('AM');
 await page.getByLabel('Descanso (min)',{exact:true}).fill('60');
 await expect(page.getByText('Selecciona horas y días de trabajo. La salida debe ser posterior a la entrada el mismo día.',{exact:true})).toBeVisible();
 await page.getByLabel('Salida AM o PM',{exact:true}).selectOption('PM');
 await expect(page.getByText('08:30 AM – 05:30 PM · 8 h 0 min al día · 40 h 0 min semanales',{exact:true})).toBeVisible();
 await page.getByLabel('Sustento de la condición',{exact:true}).fill('Condición económica de prueba automatizada');
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_LABORAL',datos:{idTrabajador:21,idCondicionEsperada:null,idHorario:1,condicionEconomica:{modalidad:'SUELDO_FIJO',monto:'1600.00',jornada:{minutos:[480,480,480,480,480,0,0],entradas:[510,510,510,510,510,-1,-1],salidas:[1050,1050,1050,1050,1050,-1,-1],pausas:[60,60,60,60,60,0,0],divisor:30}}}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
 expect(writes).toBe(0);
});


test('RRHH: incidencias de trabajador no asesor y evaluación con MFA sin escritura real',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'RRHH de prueba',iniciales:'RH',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.view','advisors.view','advisors.labor_configure']}));
 });
 const dia='2026-01-02';
 const datos={politicas:[],trabajadores:[{id:42,nombre:'Marketing de prueba'}],items:[{id:7,idTrabajador:42,fecha:dia,tipo:'PERMISO',solicitud:'Solicitud de prueba',version:1,estado:'PENDIENTE',decision:null,sustento:null,datos:{politica:1,minutos:240,alertas:['INASISTENCIA'],tardanza:0,anticipada:0,adicional:0,estadoOficial:null,entrada:null,salida:null}}]};
 const payloads:unknown[]=[];let writes=0;
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/incidencias/rrhh'),r=>r.fulfill({json:datos}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/incidencias/rrhh/decidir'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en la prueba'}});});
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Incidencias',expiraEn:300,reenviarEn:60}});});
 await page.goto(origins.backoffice+'/trabajadores?tab=incidencias');
 await expect(page.getByRole('heading',{name:'Incidencias laborales',exact:true})).toBeVisible();
 await expect(page.getByText('Marketing de prueba · '+dia,{exact:true})).toBeVisible();
 await page.getByRole('button',{name:'Evaluar incidencia',exact:true}).click();
 await page.getByLabel('Decisión de incidencia',{exact:true}).selectOption('SIN_AJUSTE');
 await page.getByLabel('Sustento',{exact:true}).fill('Justificación revisada en prueba automatizada');
 await page.getByRole('checkbox',{name:'Confirmo que revisé el sustento y las consecuencias de esta decisión.'}).check();
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_INCIDENCIA_DECIDIR',datos:{idTrabajador:42,fecha:dia,version:1,decision:'SIN_AJUSTE'}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
 expect(writes).toBe(0);
});


test('RRHH: liquidación general con revisión MFA y sin aprobación financiera',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'RRHH de prueba',iniciales:'RH',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.view','advisors.view','advisors.labor_configure']}));
 });
 const datos={trabajadores:[{id:42,nombre:'Marketing de prueba'}],monedas:[{id:1,codigo:'PEN'}],bonos:[],liquidaciones:[]};
 const huella='a'.repeat(64);const payloads:unknown[]=[];let writes=0;
 await page.route(u=>u.pathname.endsWith('/trabajadores/contratos/resumen'),r=>r.fulfill({json:[]}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-liquidaciones'),r=>r.fulfill({json:datos}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-liquidaciones/previsualizar'),r=>{
  const q=new URL(r.request().url());expect(q.searchParams.get('idTrabajador')).toBe('42');expect(q.searchParams.has('idAsesor')).toBe(false);
  return r.fulfill({json:{idTrabajador:42,periodo:q.searchParams.get('periodo'),hasta:'2026-11-15',idMoneda:1,items:[{tipo:'SUELDO',origen:77,idMoneda:1,importe:900,detalle:{desde:'2026-11-01',hasta:'2026-11-15',dias:15}}],sueldo:900,comisiones:0,bonos:0,descuentos:0,total:900,incidencias:[],huella,listo:true}});
 });
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-liquidaciones/revisar'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en la prueba'}});});
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Remuneraciones',expiraEn:300,reenviarEn:60}});});
 await page.goto(origins.backoffice+'/trabajadores?tab=liquidaciones');
 await expect(page.getByRole('heading',{name:'Bonos y liquidaciones quincenales',exact:true})).toBeVisible();
 await expect(page.getByLabel('Trabajador',{exact:true})).toHaveValue('42');
 await page.locator('input[type=month]').fill('2026-11');
 await expect(page.getByLabel('Trabajador',{exact:true})).toHaveValue('42');
 await page.getByRole('button',{name:'Calcular importe a pagar',exact:true}).click();
 await expect(page.getByText('Cálculo preliminar · Marketing de prueba',{exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:'Aprobar con MFA',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'Registrar revisión con MFA',exact:true}).click();
 await page.getByLabel('Sustento',{exact:true}).fill('Revisión de remuneración de prueba automatizada');
 await page.getByRole('checkbox',{name:'Confirmo que revisé los datos y autorizaciones aplicables.'}).check();
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_LIQ_REVISAR',datos:{idTrabajador:42,huella}});
 expect(writes).toBe(0);
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
});


test('RRHH: sedes del personal, asignación fija y autorización MFA',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','advisors.view','advisors.labor_configure','advisors.commercial_configure','hr.view']}));});
 const datos={sedes:[{id:1,nombre:'Oficina principal QA',activa:true},{id:2,nombre:'Sucursal QA',activa:true},{id:3,nombre:'Sede inactiva QA',activa:false}],trabajadores:[
 {id:42,nombre:'Márketing de prueba',codigo:'QA-42',editable:true,comercial:false,propio:false,version:null,modo:'TODAS',sedes:[],historial:[]},
 {id:43,nombre:'Asesor de prueba',codigo:'QA-43',editable:false,comercial:true,propio:false,version:null,modo:'TODAS',sedes:[],historial:[]}
 ]};
 const payloads:unknown[]=[];let writes=0;
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/rrhh-sedes'),r=>{
  if(r.request().method()!=='GET'){writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en prueba'}})}
  return r.fulfill({json:datos});
 });
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Sedes',expiraEn:300,reenviarEn:60}})});
 await page.goto(origins.backoffice+'/control-asistencia?tab=sedes');
 await expect(page.getByRole('heading',{name:'Sedes autorizadas del personal',exact:true})).toBeVisible();
 await page.getByPlaceholder('Nombre o código',{exact:true}).fill('marketing');
 await expect(page.getByText('Márketing de prueba',{exact:true})).toBeVisible();
 await expect(page.getByText('Asesor de prueba',{exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'Configurar sedes',exact:true}).click();
 await page.getByLabel('Modalidad de sede',{exact:true}).selectOption('FIJA');
 await expect(page.getByLabel('Sede inactiva QA',{exact:true})).toHaveCount(0);
 await page.getByRole('radio',{name:'Oficina principal QA',exact:true}).check();
 await page.getByLabel('Sustento de la asignación',{exact:true}).fill('Asignación autorizada de prueba automatizada');
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_SEDE',datos:{operacion:'SEDES_ASIGNAR',idTrabajador:42,versionEsperada:null,modo:'FIJA',sedes:[1]}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
 expect(writes).toBe(0);
});


test('RRHH: transición a tiempo completo mediante MFA',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','hr.view','hr.edit','advisors.labor_configure','advisors.commercial_configure']}));});
 const rows=[{idTrabajador:42,codigo:'QA-42',nombre:'Marketing de transición',cargo:'MARKETING',vinculo:'PLANILLA',idHorario:2,contratoVigente:true,otroTrabajador:true,historial:[{id:77,desde:'2020-01-01',modalidad:'SUELDO_FIJO',monto:1000,moneda:'PEN',idHorario:2,motivo:'Condición anterior',responsable:'Gerencia'}]}];
 const payloads:unknown[]=[];let writes=0;
 await page.route(u=>u.pathname.endsWith('/trabajadores/contratos/resumen'),r=>r.fulfill({json:[]}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones'),r=>r.fulfill({json:rows}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones/transicion'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en prueba'}})});
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Transición',expiraEn:300,reenviarEn:60}})});
 await page.goto(origins.backoffice+'/trabajadores?tab=remuneraciones');
 await page.getByRole('button',{name:'Ver condición',exact:true}).click();
 await page.getByRole('button',{name:'Cambiar vínculo o tipo de jornada',exact:true}).click();
 await expect(page.getByRole('heading',{name:'Transición laboral desde hoy',exact:true})).toBeVisible();
 await expect(page.getByLabel('Nuevo vínculo laboral',{exact:true})).toHaveValue('1');
 await expect(page.getByLabel('Vigente desde',{exact:true})).toBeDisabled();
 await page.getByLabel('Tipo de horario',{exact:true}).selectOption('1');
 await page.locator('#remuneracion-inicial').fill('2000.00');
 await page.getByLabel('Entrada horas',{exact:true}).selectOption('8');
 await page.getByLabel('Entrada AM o PM',{exact:true}).selectOption('AM');
 await page.getByLabel('Salida horas',{exact:true}).selectOption('5');
 await page.getByLabel('Salida AM o PM',{exact:true}).selectOption('PM');
 await page.getByLabel('Descanso (min)',{exact:true}).fill('60');
 await page.getByLabel('Sustento de la condición',{exact:true}).fill('Cambio a tiempo completo autorizado en prueba');
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_LABORAL',datos:{idTrabajador:42,idCondicionEsperada:77,idTipoVinculoLaboral:1,idHorario:1,condicionEconomica:{modalidad:'SUELDO_FIJO',monto:'2000.00'}}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
 expect(writes).toBe(0);
});


test('RRHH: corrección inicial a asesor externo sin sueldo ni jornada y con MFA',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','hr.view','hr.edit','advisors.labor_configure','advisors.commercial_configure']}));});
 const rows=[{idTrabajador:42,idAsesor:13,tipoAsesor:'INTERNO',codigo:'QA-42',nombre:'Asesora de prueba',cargo:'ASESOR_INMOBILIARIO',vinculo:'PLANILLA',idHorario:1,contratoVigente:true,otroTrabajador:true,historial:[]}];
 const payloads:unknown[]=[];let writes=0;
 await page.route(u=>u.pathname.endsWith('/trabajadores/contratos/resumen'),r=>r.fulfill({json:[]}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones'),r=>r.fulfill({json:rows}));
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/rrhh-remuneraciones/reclasificar-externo'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en prueba'}})});
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Asesores',expiraEn:300,reenviarEn:60}})});
 await page.goto(origins.backoffice+'/trabajadores?tab=remuneraciones');
 await page.getByRole('button',{name:'Regularizar',exact:true}).click();
 await page.getByRole('button',{name:'Corregir clasificación a asesor externo',exact:true}).click();
 await expect(page.getByRole('heading',{name:'Regularización de asesor externo',exact:true})).toBeVisible();
 await expect(page.getByLabel('Tipo de horario',{exact:true})).toHaveCount(0);
 await expect(page.locator('#remuneracion-inicial')).toHaveCount(0);
 await page.getByLabel('Comisión contado (%)',{exact:true}).fill('3');
 await page.getByLabel('Comisión financiada (%)',{exact:true}).fill('2');
 await page.getByLabel('Sustento de la corrección',{exact:true}).fill('Error de clasificación confirmado en prueba');
 await expect(page.getByRole('button',{name:'Confirmar con MFA',exact:true})).toBeDisabled();
 await page.getByRole('checkbox',{name:/Confirmo que revisé el acuerdo vigente/}).check();
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_LABORAL',datos:{idTrabajador:42,idAsesor:13,tasaContado:3,tasaFinanciada:2,contratoConfirmado:true}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
 expect(writes).toBe(0);
});

test('Mi asistencia: marcación e incidencias propias en dos columnas y apiladas en móvil',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'Trabajador de prueba',iniciales:'TP',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.attendance_self']}));});
 await page.route(u=>u.pathname.endsWith('/marcaciones/mias'),r=>r.fulfill({json:{aplicaAsistencia:true,fecha:'2026-12-11',minutos:480,entradaProgramada:510,salidaProgramada:1050,pausaProgramada:60,sedesAutorizadas:['Oficina QA'],marcaciones:[]}}));
 await page.route(u=>u.pathname.endsWith('/incidencias/rrhh/mias'),r=>r.fulfill({json:{trabajadores:[],politicas:[],items:[]}}));
 await page.setViewportSize({width:1600,height:950});
 await page.goto(origins.backoffice+'/mi-asistencia');
 const izquierda=page.getByRole('region',{name:'Marcación de asistencia'}),derecha=page.getByRole('region',{name:'Mis incidencias',exact:true});
 await expect(izquierda).toBeVisible();await expect(derecha).toBeVisible();
 const a=await izquierda.boundingBox(),b=await derecha.boundingBox();expect(a&&b&&b.x>a.x&&Math.abs(a.y-b.y)<5).toBeTruthy();
 await page.setViewportSize({width:390,height:844});
 await expect(derecha).toBeVisible();
 const c=await izquierda.boundingBox(),d=await derecha.boundingBox();expect(c&&d&&d.y>=c.y+c.height-1).toBeTruthy();
 expect(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth+1)).toBe(true);
});


test('Mi asistencia: cámara integrada decodifica QR y no registra sin confirmación',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 const matriz=`000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000
000011111110101001011101111101100011111110000
000010000010001100101000100100001010000010000
000010111010100010111101110001011010111010000
000010111010010001011110011101100010111010000
000010111010010101001010011001100010111010000
000010000010110010011110100010001010000010000
000011111110101010101010101010101011111110000
000000000000001110010100001000100000000000000
000010100011000101010101111100011001001010000
000001001100110101000000101000011011000010000
000010101111001111110110111101110110101010000
000010111101101100100011101000100100010100000
000010000010100010011000100110011011010110000
000000001101000100111001110110011011000010000
000011000110101101010111000101110110101010000
000010001101001011100010010000100100010100000
000010001110110100111111010110011011010110000
000010011000101011101010000010011011000010000
000001010011001011001111011011110110101010000
000010001100001110011010001110100100010100000
000011110011110011101001100010011011010110000
000011010001000001111101100110011011000010000
000000100010010101110001011101110110101010000
000001101001111001000100001000100100010100000
000010010010001101010101111110011011010110000
000001101001000111000000101000011011000010000
000011000010101010110110111101110110101010000
000000010001110111100011101000100100010000000
000011110110010110011000100110011111110110000
000000000000101011111001110110001000100010000
000011111110110110010111000101101010101010000
000010000010010111100010010000111000110100000
000010111010010001011111010110011111110110000
000010111010001110101010000110010100100000000
000010111010100101101111011101111100101010000
000010000010010101111010001000101001010000000
000011111110100100001001100110001011110010000
000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000
000000000000000000000000000000000000000000000`.split('\n');
 await page.context().addInitScript(rows=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'Trabajador de prueba',iniciales:'TP',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.attendance_self']}));
  let solicitudes=0;
  Object.defineProperty(navigator.mediaDevices,'getUserMedia',{configurable:true,value:async()=>{
   if(++solicitudes>1)throw new DOMException('No autorizado','NotAllowedError');
   const c=document.createElement('canvas');c.width=c.height=rows.length*10;
   const ctx=c.getContext('2d')!;
   function pintar(){ctx.fillStyle='#fff';ctx.fillRect(0,0,c.width,c.height);ctx.fillStyle='#000';rows.forEach((r,y)=>r.split('').forEach((b,x)=>{if(b==='1')ctx.fillRect(x*10,y*10,10,10)}))}
   const stream=c.captureStream(15);const track=stream.getVideoTracks()[0];
   const timer=window.setInterval(()=>{if(track.readyState==='ended'){window.clearInterval(timer);document.documentElement.dataset.qaCamera='detenida';return;}pintar();},60);
   pintar();document.documentElement.dataset.qaCamera='activa';return stream;
  }});
 },matriz);
 let writes=0;
 await page.route(u=>u.pathname.endsWith('/marcaciones/mias'),r=>r.fulfill({json:{aplicaAsistencia:true,fecha:'2026-12-11',minutos:480,entradaProgramada:510,salidaProgramada:1050,pausaProgramada:60,sedesAutorizadas:['Oficina QA'],marcaciones:[]}}));
 await page.route(u=>u.pathname.endsWith('/incidencias/rrhh/mias'),r=>r.fulfill({json:{trabajadores:[],politicas:[],items:[]}}));
 await page.route(u=>u.pathname.endsWith('/marcaciones/marcar'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en prueba'}})});
 await page.goto(origins.backoffice+'/mi-asistencia');
 const boton=page.getByRole('button',{name:'Escanear QR con cámara',exact:true});
 await boton.click();
 await expect(page.getByPlaceholder('Escanea el QR o pega el código')).toHaveValue('a'.repeat(64),{timeout:15000});
 await expect(page.getByRole('dialog',{name:'Escanear QR de asistencia'})).toHaveCount(0);
 await expect(page.locator('html')).toHaveAttribute('data-qa-camera','detenida');
 await expect(page.getByRole('button',{name:'Marcar entrada',exact:true})).toBeEnabled();
 expect(writes).toBe(0);
 await boton.click();
 await expect(page.getByText(/Permite el acceso a la cámara en el navegador/)).toBeVisible();
 await page.getByRole('button',{name:'Cancelar',exact:true}).click();
 const input=page.getByPlaceholder('Escanea el QR o pega el código');
 await input.fill('https://otro.example/mi-asistencia#qr='+'a'.repeat(64));
 await expect(page.getByRole('button',{name:'Marcar entrada',exact:true})).toBeDisabled();
 await input.fill(origins.backoffice+'/mi-asistencia#qr='+'a'.repeat(64));
 await expect(page.getByRole('button',{name:'Marcar entrada',exact:true})).toBeEnabled();
 expect(writes).toBe(0);
});


test('Mi asistencia: asesor sin jornada queda excluido del menú, buscador y acceso directo',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:26,usuario:'00000026',nombreMostrar:'Asesor de prueba',iniciales:'AP',requiereCambioPassword:false,autoridades:['ROLE_ASESOR','dashboard.view','crm.view','hr.attendance_self']}));});
 let aplica=false,writes=0;
 await page.route(u=>u.pathname.endsWith('/marcaciones/mias'),r=>r.fulfill({json:{aplicaAsistencia:aplica,fecha:'2026-12-11',minutos:aplica?480:null,entradaProgramada:aplica?510:null,salidaProgramada:aplica?1050:null,sedesAutorizadas:['Oficina QA'],marcaciones:[]}}));
 await page.route(u=>u.pathname.endsWith('/marcaciones/marcar'),r=>{writes++;return r.fulfill({status:400,json:{message:'Escritura bloqueada en prueba'}})});
 await page.route(u=>u.pathname.endsWith('/incidencias/rrhh/mias'),r=>r.fulfill({json:{trabajadores:[],politicas:[],items:[]}}));
 await page.setViewportSize({width:1440,height:900});
 await page.goto(origins.backoffice+'/mi-asistencia');
 await expect(page.getByRole('heading',{name:'No te corresponde marcar asistencia'})).toBeVisible();
 await expect(page.getByRole('link',{name:'Marcar asistencia',exact:true})).toHaveCount(0);
 await expect(page.getByRole('button',{name:'Escanear QR con cámara'})).toHaveCount(0);
 await page.getByRole('searchbox',{name:'Buscador global'}).fill('Marcar asistencia');
 await expect(page.getByRole('button',{name:'Marcar asistencia',exact:true})).toHaveCount(0);
 await page.setViewportSize({width:390,height:844});
 await page.getByRole('button',{name:'Abrir menú de navegación'}).click();
 await expect(page.getByRole('dialog',{name:'Menú de navegación'}).getByRole('link',{name:'Marcar asistencia',exact:true})).toHaveCount(0);
 await page.getByRole('button',{name:'Cerrar menú'}).click();
 aplica=true;
 await page.reload();
 await expect(page.getByRole('button',{name:'Escanear QR con cámara'})).toBeVisible();
 await page.getByRole('button',{name:'Abrir menú de navegación'}).click();
 await expect(page.getByRole('dialog',{name:'Menú de navegación'}).getByRole('link',{name:'Marcar asistencia',exact:true})).toBeVisible();
 expect(writes).toBe(0);
});


test('Mi asistencia: permiso GPS denegado, recuperación previa al QR y envío seguro',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:8,usuario:'00000008',nombreMostrar:'Trabajador de prueba',iniciales:'TP',requiereCambioPassword:false,autoridades:['ROLE_RRHH','dashboard.view','hr.attendance_self']}));
  let intentos=0;
  Object.defineProperty(navigator,'geolocation',{configurable:true,value:{watchPosition(ok:PositionCallback,fail:PositionErrorCallback){const id=++intentos;window.setTimeout(()=>{if(id===1)fail({code:1,message:'Denied',PERMISSION_DENIED:1,POSITION_UNAVAILABLE:2,TIMEOUT:3});else ok({coords:{latitude:-6.7,longitude:-79.8,accuracy:15,altitude:null,altitudeAccuracy:null,heading:null,speed:null},timestamp:Date.now()});},10);return id;},clearWatch(){}}});
 });
 const enviados:unknown[]=[];
 await page.route(u=>u.pathname.endsWith('/marcaciones/mias'),r=>r.fulfill({json:{aplicaAsistencia:true,fecha:'2026-12-11',minutos:480,sedesAutorizadas:['Oficina QA'],marcaciones:[]}}));
 await page.route(u=>u.pathname.endsWith('/incidencias/rrhh/mias'),r=>r.fulfill({json:{trabajadores:[],politicas:[],items:[]}}));
 await page.route(u=>u.pathname.endsWith('/marcaciones/marcar'),r=>{enviados.push(r.request().postDataJSON());return r.fulfill({json:{id:1,tipo:'ENTRADA',hora:'2026-12-11T14:00:00Z',sede:'Oficina QA'}})});
 await page.goto(origins.backoffice+'/mi-asistencia');
 await page.getByRole('button',{name:'Verificar ubicación',exact:true}).click();
 await expect(page.getByText(/Permiso de ubicación denegado/)).toBeVisible();
 await expect(page.getByText('Cómo habilitar la ubicación')).toBeVisible();
 expect(enviados).toHaveLength(0);
 await page.getByRole('button',{name:'Reintentar ubicación',exact:true}).click();
 await expect(page.getByText(/Ubicación disponible \(±15 m\)/)).toBeVisible();
 expect(enviados).toHaveLength(0);
 await page.getByPlaceholder('Escanea el QR o pega el código').fill('a'.repeat(64));
 await page.getByRole('button',{name:'Marcar entrada',exact:true}).click();
 await expect(page.getByText(/Entrada registrada a las/)).toBeVisible();
 expect(enviados).toEqual([{codigo:'a'.repeat(64),tipo:'ENTRADA',lat:-6.7,lon:-79.8,precision:15}]);
});


test('Historial integrado: entrada de hoy, par pendiente y asistencia oficial sin duplicación',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','hr.view','advisors.view','advisors.labor_configure','advisors.commercial_configure']}));});
 const hoy=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const ayer=new Date(Date.parse(hoy+'T12:00:00Z')-86400000).toISOString().slice(0,10);
 const marca=(id:number,w:number,nombre:string,d:string,tipo:'ENTRADA'|'SALIDA')=>({id,idTrabajador:w,idJornada:w+10,idCondicion:w+20,asesor:nombre,fecha:d,tipo,hora:d+(tipo==='ENTRADA'?'T14:28:54Z':'T23:00:00Z'),sede:'Oficina QA',distancia:4.83,precision:8.7,minutosProgramados:540,entradaProgramada:480,salidaProgramada:1080,pausaProgramada:60});
 const marcaciones=[marca(1,2,'Trabajador Entrada',hoy,'ENTRADA'),marca(2,3,'Trabajador Par',ayer,'ENTRADA'),marca(3,3,'Trabajador Par',ayer,'SALIDA'),marca(4,4,'Trabajador Oficial',ayer,'ENTRADA'),marca(5,4,'Trabajador Oficial',ayer,'SALIDA')];
 const registros=[{id:9,idTrabajador:4,idJornada:14,idCondicion:24,asesor:'Trabajador Oficial',fecha:ayer,estado:'PRESENTE',minutos:540,sueldo:1500,moneda:'PEN',divisor:30,motivo:'Validado en QA',justificacion:null,descuento:0,version:1,responsable:'Gerencia',historial:[],validacionQr:{entrada:4,salida:5,responsable:'Gerencia',fecha:ayer+'T23:10:00Z'}}];
 const payloads:unknown[]=[];
 await page.route(u=>u.pathname.endsWith('/rrhh-asistencia'),r=>r.fulfill({json:{trabajadores:[],registros,marcaciones}}));
 await page.route(u=>u.pathname.endsWith('/marcaciones/control'),r=>r.fulfill({json:{sedes:[],marcaciones:[]}}));
 await page.route(u=>u.pathname.endsWith('/marcaciones/terminales'),r=>r.fulfill({json:{terminales:[]}}));
 await page.route(u=>u.pathname.endsWith('/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Asesores',expiraEn:300,reenviarEn:60}});});
 await page.goto(origins.backoffice+'/control-asistencia?tab=horarios');
 const entrada=page.getByRole('article').filter({has:page.getByRole('heading',{name:'Trabajador Entrada',exact:true})}),par=page.getByRole('article').filter({has:page.getByRole('heading',{name:'Trabajador Par',exact:true})}),oficial=page.getByRole('article').filter({has:page.getByRole('heading',{name:'Trabajador Oficial',exact:true})});
 await expect(entrada.getByText('Entrada registrada',{exact:true})).toBeVisible();
 await expect(entrada.getByText('Pendiente',{exact:true})).toBeVisible();
 await expect(entrada.getByRole('button',{name:'Validar como presente'})).toHaveCount(0);
 await expect(oficial).toHaveCount(1);
 await expect(oficial.getByText('Presente validado',{exact:true})).toBeVisible();
 await oficial.getByText('Trazabilidad y revisión',{exact:true}).click();
 await expect(oficial.getByText(/Validación QR: entrada #4 · salida #5/)).toBeVisible();
 await par.getByRole('button',{name:'Validar como presente'}).click();
 await par.getByLabel('Sustento de revisión',{exact:true}).fill('Revisión presencial automatizada QA');
 await par.getByRole('button',{name:'Validar con MFA'}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_ASISTENCIA',datos:{idTrabajador:3,fecha:ayer,estado:'PRESENTE'}});
});


test('Condiciones de asesores: solo activos, comisión heredada de Trabajadores y personalización MFA',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>localStorage.setItem('monolithe_user',JSON.stringify({idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia QA',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','hr.view','advisors.view','advisors.conditions_view','advisors.commercial_configure']})));
 const version={id:10,desde:'2020-01-01',sueldo:0,moneda:'PEN',horario:null,esquema:'SOLO_COMISION',motivo:'Alta desde Trabajadores',actor:1,creadoEn:'2020-01-01T12:00:00Z'};
 const asesores=[{id:14,codigo:'ASE-014',nombre:'Asesora activa QA',tipo:'INTERNO',operativo:true,externoRegistrado:false,idTrabajador:26,horarioActual:null,laborales:[version],comerciales:[],personalizadas:[]},{id:15,codigo:'ASE-015',nombre:'Asesor histórico QA',tipo:'INTERNO',operativo:false,externoRegistrado:false,laborales:[version],comerciales:[],personalizadas:[]}];
 const payloads:unknown[]=[];
 await page.route(u=>u.pathname.endsWith('/crm/asesores-fundamentos'),r=>r.fulfill({json:{motorHabilitado:true,politicas:[{id:1,desde:'2020-01-01',tasaContado:4,tasaFinanciada:2,motivo:'QA',actor:null,creadoEn:'2020-01-01T12:00:00Z'}],horarios:[],monedas:[],asesores}}));
 await page.route(u=>u.pathname.endsWith('/asesores-fundamentos/mfa/iniciar'),r=>{payloads.push(r.request().postDataJSON());return r.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Asesores',expiraEn:300,reenviarEn:60}});});
 await page.goto(origins.backoffice+'/asesores?tab=condiciones');
 await expect(page.getByText('1 de 1 asesores',{exact:true})).toBeVisible();
 await expect(page.getByRole('button',{name:/Asesor histórico QA/})).toHaveCount(0);
 await page.getByRole('button',{name:/Asesora activa QA/}).click();
 await expect(page.getByText('Aplica la política general vigente. No necesita una versión individual.')).toBeVisible();
 await page.getByRole('button',{name:'Personalizar comisión',exact:true}).click();
 await page.getByLabel('Comisión contado (%)',{exact:true}).fill('5');
 await page.getByLabel('Comisión financiada (%)',{exact:true}).fill('3');
 await page.getByLabel('Motivo / sustento',{exact:true}).fill('Tasas comerciales QA');
 await page.getByRole('button',{name:'Confirmar con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_TASAS',datos:{idAsesor:14,usarGeneral:false,tasaContado:5,tasaFinanciada:3}});
});
