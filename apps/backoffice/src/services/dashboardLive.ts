
import {crmBackend,type CrmOperacionItem,type CrmProspect} from './crmBackend';
import {coreService} from './coreService';
import {securityApi} from './securityApi';
import {anulacionesBackend} from './anulacionesBackend';
import {ApiError,coreApi} from '../lib/apiClient';
import type {Permission,RoleName} from '../types';
import type {RangoCrm} from '../utils/crmPeriodo';
import type {Reporte,Registro} from '../utils/asesoresReportes';

export type Metric={label:string;value:number|string|null;unit?:'PEN'|'%';note:string};
export type Plot={title:string;rows:{label:string;value:number;second?:number}[];legend?:[string,string];unit?:'PEN'|'%'};
export type Section={title:string;href:string;metrics:Metric[];plots:Plot[];error?:string};
type Project={id:number;name:string};
type Scope={role:RoleName;can:(p:Permission)=>boolean;rango:RangoCrm;project?:Project};
const metric=(label:string,value:Metric['value'],note:string,unit?:Metric['unit']):Metric=>({label,value,note,unit});
const plot=(title:string,rows:Plot['rows'],unit?:Plot['unit'],legend?:Plot['legend']):Plot=>({title,rows,unit,legend});
export const limaToday=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const day=(s:string)=>s.slice(0,10);
const previousDay=(s:string)=>new Date(Date.parse(day(s)+'T00:00:00Z')-86400000).toISOString().slice(0,10);
const inRange=(v:unknown,r:RangoCrm)=>{if(typeof v!=='string'||!v)return false;const t=Date.parse(v.length===10?v+'T00:00:00-05:00':v);return Number.isFinite(t)&&t>=Date.parse(r.desde)&&t<Date.parse(r.hastaExclusivo);};
const group=<T,>(rows:T[],label:(r:T)=>string,value:(r:T)=>number=()=>1)=>{const m=new Map<string,number>();for(const r of rows){const k=label(r)||'Sin clasificar';const n=value(r);if(!Number.isFinite(n))throw Error('Importe inválido en la respuesta.');m.set(k,(m.get(k)??0)+n);}return [...m].map(([label,value])=>({label,value})).sort((a,b)=>b.value-a.value||a.label.localeCompare(b.label));};
const sum=(rows:Registro[],key:string)=>{const m=new Map<string,number>();for(const r of rows){const n=Number(r[key]);if(r[key]==null||!Number.isFinite(n)||typeof r.moneda!=='string'||!r.moneda)throw Error('Importe o moneda no disponibles.');m.set(r.moneda,(m.get(r.moneda)??0)+n);}return m.size?[...m].map(([c,n])=>new Intl.NumberFormat('es-PE',{style:'currency',currency:c}).format(n)).join(' · '):'Sin importes';};
const code=(s:string)=>s.trim().toUpperCase();
async function all<T>(load:(page:number)=>Promise<{items:T[];total:number}>,key:(x:T)=>string):Promise<T[]>{
 const out:T[]=[];const ids=new Set<string>();let total:number|undefined;
 for(let p=1;p<=100;p++){const r=await load(p);if(!Array.isArray(r.items)||!Number.isSafeInteger(r.total)||r.total<0)throw Error('Respuesta incompleta.');if(total===undefined)total=r.total;else if(total!==r.total)throw Error('Los registros cambiaron durante la consulta. Reintenta.');for(const x of r.items){const k=key(x);if(ids.has(k))throw Error('Registros duplicados durante la consulta.');ids.add(k);out.push(x);}if(out.length===total)return out;if(out.length>total||!r.items.length)break;}
 throw Error('No se pudo obtener el conjunto completo de registros. Acota el periodo o consulta el módulo.');
}
async function sales(s:Scope):Promise<Section>{
 const raw=await all<CrmOperacionItem>(pagina=>crmBackend.listarOperaciones({pagina,tamano:100}),x=>x.tipo+':'+x.id);
 // La bandeja comercial agrupa reservas: una operación puede abarcar más de un proyecto.
 const scoped=raw.filter(x=>!s.project||x.proyecto===s.project.name||
   (x.lotes_grupo??[]).some(l=>(l as typeof l & {proyecto?:string}).proyecto===s.project?.name));
 const period=scoped.filter(x=>inRange(x.fecha,s.rango));
 const sales=period.filter(x=>x.tipo==='VENTA'),reservas=period.filter(x=>x.tipo==='SEPARACION');
 const formal=sales.filter(x=>['CONTRATADA','COMPLETADA'].includes(code(x.estado)));
 const active=scoped.filter(x=>x.tipo==='SEPARACION'&&(x.lotes_grupo?.length
   ?x.lotes_grupo.some(l=>code(l.estado)==='VIGENTE'&&(!s.project||(l as typeof l & {proyecto?:string}).proyecto===s.project.name))
   :code(x.estado)==='VIGENTE'));
 const time=new Map<string,{label:string;value:number;second:number}>();
 for(const x of period){const label=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit'}).format(new Date(x.fecha.length===10?x.fecha+'T00:00:00-05:00':x.fecha));const row=time.get(label)??{label,value:0,second:0};if(x.tipo==='VENTA')row.value++;else row.second++;time.set(label,row);}
 return {title:s.role==='Asesor'?'Mis operaciones comerciales':'Operaciones comerciales',href:'/ventas',metrics:[
 metric('Ventas contratadas en la bandeja',formal.length,'Fecha de registro y estado actual contratado o completado'),
 metric('Ventas registradas',sales.length,'Todos los estados, fecha de registro'),
 metric('Operaciones de separación',reservas.length,'Grupos según bandeja comercial; fecha de registro'),
 metric('Operaciones con separación vigente',active.length,'Incluye grupos con al menos una reserva vigente; situación actual')
 ],plots:[plot('Ventas y separaciones por mes',[...time.values()].sort((a,b)=>a.label.localeCompare(b.label)),undefined,['Ventas registradas','Separaciones']),plot('Ventas por estado',group(sales,x=>x.estado_visible??x.estado)),...(s.role==='Asesor'?[]:[plot('Ventas formalizadas por asesor',group(formal,x=>x.asesor??'Sin asesor'))]),plot('Ventas formalizadas por proyecto',group(formal,x=>x.proyecto))]};
}
async function crm(s:Scope):Promise<Section>{
 const idProyecto=s.project?.id;
 const period=await all<CrmProspect>(pagina=>crmBackend.buscarPeriodo({...s.rango,idProyecto,pagina,tamano:100}),x=>String(x.id_prospecto));
 const current=await all<CrmProspect>(pagina=>crmBackend.buscarSinPeriodo({idProyecto,pagina,tamano:100}),x=>String(x.id_prospecto));
 const global=s.can('crm.scope_all')&&s.role!=='Asesor';
 const summary=global?await crmBackend.resumenPeriodo(s.rango.desde,s.rango.hastaExclusivo,idProyecto):null;
 const count=(c:string)=>period.filter(x=>x.categoria===c).length;
 const total=summary?.total??period.length,converted=summary?.compradores??count('COMPRADOR');
 return {title:s.role==='Asesor'?'Mi cartera comercial':'Cartera y captación',href:'/crm',metrics:[
 metric('Prospectos del periodo',total,'Según selección de fechas de CRM'),
 metric('Potenciales',summary?.potenciales??count('POTENCIAL'),'Categoría comercial'),
 metric('Compradores',converted,'Categoría comercial del periodo'),
 metric('Proporción de compradores',total?converted/total*100:null,'Compradores / registros del periodo; no es una conversión histórica','%'),
 metric('Cartera activa',current.filter(x=>x.categoria==='LEAD'||x.categoria==='POTENCIAL').length,'Situación actual'),
 ...(global?[metric('Sin asesor',summary?.sinAsesor??null,'Resumen CRM del periodo')]:[])
 ],plots:[plot('Cartera actual por etapa',group(current,x=>x.estado_nombre||x.estado_codigo)),plot('Captación por origen',group(period,x=>x.origen_nombre||x.origen_codigo)),...(global?[plot('Prospectos por asesor',group(current,x=>x.asesor_nombre||'Sin asignar'))]:[])]};
}
async function inventory(s:Scope):Promise<Section>{
 const projects=(await coreService.getActiveProjects()).filter(x=>x.activo&&(!s.project||x.idProyecto===s.project.id));
 const lots=(await Promise.all(projects.map(p=>coreService.searchLots({idProyecto:p.idProyecto,activo:true})))).flat();
 const unique=new Set(lots.map(x=>x.idLote));if(unique.size!==lots.length)throw Error('Inventario duplicado.');
 const counts=group(lots,x=>x.codigoEstadoLote??'Sin estado');
 return {title:'Inventario inmobiliario',href:'/plano',metrics:[metric('Lotes activos',lots.length,'Inventario actual de proyectos activos'),...['DISPONIBLE','RESERVADO','VENDIDO','BLOQUEADO','NO_DISPONIBLE'].map((k,i)=>metric(['Disponibles','Separados','Vendidos','Bloqueados','No disponibles'][i],counts.find(x=>x.label===k)?.value??0,'Estado actual'))],plots:[plot('Distribución del inventario',counts),plot('Disponibles por proyecto',group(lots.filter(x=>x.codigoEstadoLote==='DISPONIBLE'),x=>x.nombreProyecto??'Sin proyecto'))]};
}
async function finance(s:Scope):Promise<Section>{
 const r=await crmBackend.listarHistorialFinanciero({desde:day(s.rango.desde),hasta:previousDay(s.rango.hastaExclusivo),proyecto:s.project?.name,moneda:'PEN',pagina:1,tamano:1,periodo:true});
 if(!r.resumen)throw Error('El resumen financiero no está disponible.');
 const v=r.resumen;
 return {title:'Flujo financiero · PEN',href:'/finanzas',metrics:[
 metric('Ingresos confirmados',v.confirmado,'Por fecha de confirmación','PEN'),metric('Egresos confirmados',v.egresos,'Por fecha de confirmación','PEN'),metric('Flujo neto',v.neto,'Ingresos menos egresos','PEN'),metric('Cobros por revisar',v.registrado,'Sin confirmar','PEN'),metric('Egresos pendientes',v.egresosPendientes,'Desembolsos pendientes','PEN'),metric('Pagos rechazados',v.rechazado,'No constituyen ingresos','PEN')
 ],plots:[plot('Ingresos y egresos',r.meses.map(m=>({label:m.mes,value:m.confirmado,second:m.egresos})),'PEN',['Ingresos','Egresos']),...['ingresosProyecto','egresosFuente'].map((g,i)=>plot(i?'Egresos por concepto':'Ingresos por proyecto',(r.graficos??[]).filter(x=>x.grupo===g).map(x=>({label:x.nombre,value:x.monto})),'PEN'))]};
}
async function debt(s:Scope):Promise<Section>{
 const r=await crmBackend.listarCarteraFinancieraReal({vista:'PLANES',...s.rango,proyecto:s.project?.name,pagina:1,tamano:1});
 const v=r.resumen;if(!v||v.montoVencido<0||v.saldoCuotas<0||v.montoVencido>v.saldoCuotas)throw Error('No se obtuvo un resumen de cartera coherente.');
 return {title:'Cartera de financiamiento',href:'/financiamiento',metrics:[metric('Saldo de cuotas',v.saldoCuotas,'Saldo actual de ventas del periodo','PEN'),metric('Saldo vencido',v.montoVencido,'Saldo pendiente real, incluidos abonos parciales','PEN'),metric('Próximo a vencer',v.montoProximo,'Según cartera financiera','PEN'),metric('Morosidad',v.saldoCuotas>0?v.montoVencido/v.saldoCuotas*100:null,'Saldo vencido / saldo de cuotas','%'),metric('Planes de pago',v.planes,'Ventas del periodo'),metric('Inicial por conciliar',v.inicialPorConciliar,'Saldo actual','PEN')],plots:[plot('Composición de la cartera',[{label:'Vencido',value:v.montoVencido},{label:'No vencido',value:v.saldoCuotas-v.montoVencido}],'PEN')]};
}
type CommercialTotals={ventasDisponibles:boolean;comisionesDisponibles:boolean;ventas:{moneda:string;cantidad:number;importe:number}[];comisiones:{moneda:string;generadas:number;pagadas:number;aprobadas:number;bloqueadas:number;reservadas:number}[];situaciones:{situacion:string;cantidad:number}[]};
async function commercialTotals(s:Scope):Promise<Section|null>{
 const roles:Partial<Record<RoleName,string>>={Gerencia:'GERENCIA',Asesor:'ASESOR','Supervisor comercial':'SUPERVISOR_COMERCIAL',Finanzas:'FINANZAS'};
 const rol=roles[s.role];if(!rol)throw Error('Rol no habilitado');
 const params=new URLSearchParams({rol,desde:s.rango.desde,hastaExclusivo:s.rango.hastaExclusivo});
 if(s.project)params.set('idProyecto',String(s.project.id));
 const r=await coreApi.get<CommercialTotals>('/dashboard/comercial?'+params,{cache:'no-store'});
 if(!Array.isArray(r.ventas)||!Array.isArray(r.comisiones)||!Array.isArray(r.situaciones))throw Error('Respuesta incompleta');
 const money=(rows:{moneda:string}[],key:string)=>rows.length?rows.map(x=>{const v=(x as unknown as Record<string,unknown>)[key];if(typeof v!=='number'||!Number.isFinite(v))throw Error('Importe inválido');return new Intl.NumberFormat('es-PE',{style:'currency',currency:x.moneda}).format(v);}).join(' · '):'Sin importes';
 const metrics:Metric[]=[];const plots:Plot[]=[];
 if(r.ventasDisponibles){metrics.push(metric(s.role==='Asesor'?'Mis ventas formalizadas':'Ventas formalizadas',r.ventas.reduce((n,x)=>n+x.cantidad,0),'Contratadas o completadas al corte; fecha de registro'),metric(s.role==='Asesor'?'Importe atribuido de mis ventas':'Importe de ventas formalizadas',money(r.ventas,'importe'),s.role==='Asesor'?'Según participación del asesor, separado por moneda':'Precio de venta, separado por moneda'));}
 if(r.comisionesDisponibles){metrics.push(metric('Comisiones generadas',money(r.comisiones,'generadas'),'Por fecha de generación; excluye anuladas'),metric('Comisiones pagadas',money(r.comisiones,'pagadas'),'Por fecha de pago; incluye comisiones conservadas'),metric('Comisiones aprobadas disponibles',money(r.comisiones,'aprobadas'),'Situación actual de comisiones del periodo'),metric('Comisiones bloqueadas',money(r.comisiones,'bloqueadas'),'Situación actual de comisiones del periodo'),metric('Comisiones reservadas',money(r.comisiones,'reservadas'),'Incluidas en liquidaciones'));plots.push(plot('Comisiones por situación',r.situaciones.map(x=>({label:x.situacion,value:x.cantidad}))));}
 if(!metrics.length)return null;
 return {title:s.role==='Asesor'?'Mis ventas y comisiones':'Resultados económicos comerciales',href:'/ventas',metrics,plots};
}
async function advisorReport(s:Scope):Promise<Section>{
 if(s.project)throw Error('El reporte de asesores no admite proyecto. Selecciona todos los proyectos para consultarlo.');
 const desde=day(s.rango.desde),hasta=[previousDay(s.rango.hastaExclusivo),limaToday()].sort()[0];
 if(desde>hasta)throw Error('El reporte no admite fechas futuras.');
 const r=await coreApi.get<Reporte>('/crm/asesores-fundamentos/reportes?'+new URLSearchParams({desde,hasta}).toString(),{cache:'no-store'});
 const range=(v:unknown)=>typeof v==='string'&&v.slice(0,10)>=desde&&v.slice(0,10)<=hasta;
 const metrics=[metric('Comisiones en el reporte',r.comisiones.length,'Generadas o pagadas dentro del rango')];
 const plots=[plot('Comisiones por situación',group(r.comisiones,x=>String(x.situacion??'Sin estado')))]; 
 if(s.role==='Gerencia'){const signed=r.ventas.filter(x=>x.estado!=='ANULADA'&&x.elegible===true&&range(x.firma));const distinct=[...new Map(signed.map(x=>[x.id,x])).values()];metrics.unshift(metric('Importe de ventas elegibles para comisión',sum(distinct,'precio'),'Firma contractual en el periodo y elegibilidad actual; no es total de ventas'));}
 if(r.laboral&&s.role!=='Asesor'){metrics.push(metric('Asesores operativos',r.asesores.filter(x=>x.operativo).length,'Situación actual'),metric('Asistencias registradas',r.asistencias.length,'Periodo seleccionado'),metric('Incidencias laborales',r.incidenciasLaborales?.length??null,'Periodo seleccionado'),metric('Liquidaciones',r.liquidaciones.length,'Quincenas del periodo'),metric('Bonos que cumplen meta',sum(r.bonos.filter(x=>x.estado==='CUMPLE'),'monto'),'Según reporte de asesores'),metric('Descuentos propuestos',sum(r.asistencias.filter(x=>Number(x.descuento)>0),'descuento'),'Propuestas de asistencia; no equivalen a egresos'));plots.push(plot('Asistencia por estado',group(r.asistencias,x=>String(x.estado??'Sin estado'))),plot('Liquidaciones por estado',group(r.liquidaciones,x=>String(x.estado??'Sin estado'))));}
 return {title:'Asesores y comisiones',href:'/asesores?tab=reportes',metrics,plots};
}
async function workers():Promise<Section>{const r=await coreService.getWorkers();return {title:'Equipo humano',href:'/trabajadores',metrics:[metric('Trabajadores activos',r.filter(x=>x.informacionLaboral.codigoEstadoTrabajador==='ACTIVO').length,'Situación actual'),metric('Trabajadores registrados',r.length,'Situación actual')],plots:[plot('Trabajadores por estado',group(r,x=>x.informacionLaboral.estadoTrabajador)),plot('Activos por área',group(r.filter(x=>x.informacionLaboral.codigoEstadoTrabajador==='ACTIVO'),x=>x.informacionLaboral.area))]};}
async function legal(s:Scope):Promise<Section>{
 if(s.role==='Asesoría Legal'){const r=await all(p=>anulacionesBackend.listarCasosLegales(p,100),x=>String(x.idSolicitud));const period=r.filter(x=>inRange(x.fechaSolicitud,s.rango));return {title:'Expedientes jurídicos',href:'/anulaciones',metrics:[metric('Pendientes de revisión jurídica',r.length,'Bandeja actual'),metric('Pendientes solicitados en el periodo',period.length,'Fecha de solicitud'),metric('Pendientes sin documentos registrados',r.filter(x=>x.documentosRegistrados===0).length,'Bandeja actual'),metric('Pendientes que requieren revisión financiera',r.filter(x=>x.requiereRevisionFinanciera).length,'Bandeja actual')],plots:[plot('Motivos de expedientes pendientes',group(period,x=>x.categoriaMotivo))]};}
 const r=await anulacionesBackend.listar({pagina:1,tamano:1,desde:day(s.rango.desde),hasta:previousDay(s.rango.hastaExclusivo),proyecto:s.project?.name});
 if(!r.indicadores)throw Error('No hay resumen de expedientes disponible.');
 return {title:'Anulaciones y expedientes',href:'/anulaciones',metrics:[metric('Solicitudes abiertas',r.indicadores.abiertas,'Según bandeja de anulaciones'),metric('En Finanzas',r.indicadores.finanzas,'Según bandeja de anulaciones'),metric('En Legal',r.indicadores.legal,'Según bandeja de anulaciones'),metric('Ejecutadas',r.indicadores.ejecutadas,'Según bandeja de anulaciones')],plots:[]};
}
async function admin(s:Scope):Promise<Section>{
 const r=await securityApi.listarUsuarios();return {title:'Usuarios y seguridad',href:'/usuarios',metrics:[metric('Usuarios registrados',r.length,'Situación actual'),metric('Usuarios activos',r.filter(x=>x.estado==='ACTIVO').length,'Situación actual')],plots:[plot('Usuarios por estado',group(r,x=>x.estadoNombre||x.estado))]};
}
export async function loadDashboard(s:Scope):Promise<Section[]>{
 const jobs:{title:string;href:string;run:()=>Promise<Section|null>}[]=[];
 const add=(title:string,href:string,run:()=>Promise<Section|null>)=>jobs.push({title,href,run});
 const commercial=['Gerencia','Asesor','Supervisor comercial','Finanzas'].includes(s.role);
 if(commercial&&s.can('sales.view')&&!(s.role==='Asesor'&&s.can('sales.scope_all')))add('Operaciones comerciales','/ventas',()=>sales(s));
 if(['Gerencia','Asesor','Supervisor comercial','Marketing'].includes(s.role)&&s.can('crm.view')&&!(s.role==='Asesor'&&s.can('crm.scope_all')))add('Cartera comercial','/crm',()=>crm(s));
 if(['Gerencia','Asesor','Supervisor comercial'].includes(s.role)&&s.can('lots.view'))add('Inventario','/plano',()=>inventory(s));
 if(['Gerencia','Finanzas'].includes(s.role)&&s.can('finance.view'))add('Finanzas','/finanzas',()=>finance(s));
 if(['Gerencia','Finanzas'].includes(s.role)&&s.can('financing.view'))add('Cartera de financiamiento','/financiamiento',()=>debt(s));
 // RRHH consulta las comisiones y liquidaciones desde su reporte laboral, no desde el bloque comercial.
 if(commercial&&s.can('sales.view'))add('Resultados económicos comerciales','/ventas',()=>commercialTotals(s));
 if(['Gerencia','RRHH'].includes(s.role)&&s.can('advisors.view')&&!s.project)add('Comisiones','/asesores',()=>advisorReport(s));
 if(['Gerencia','RRHH'].includes(s.role)&&s.can('hr.view')&&!s.project)add('Equipo humano','/trabajadores',workers);
 if((s.role==='Asesoría Legal'&&s.can('annulments.view')&&s.can('annulments.review_legal'))||(['Gerencia','Finanzas'].includes(s.role)&&s.can('annulments.view')))add('Expedientes','/anulaciones',()=>legal(s));
 if(s.role==='Administrador'&&s.can('users.view'))add('Usuarios y seguridad','/usuarios',()=>admin(s));
 if(s.role==='Administrador'&&s.can('audit.view'))add('Auditoría','/auditoria',async()=>{const r=await securityApi.listarAuditoria();const period=r.filter(x=>inRange(x.fechaEvento,s.rango));return {title:'Auditoría reciente',href:'/auditoria',metrics:[metric('Eventos consultados',period.length,'Solo registros devueltos por la API de auditoría')],plots:[plot('Resultados de los eventos consultados',group(period,x=>x.resultado))]};});
 if(s.role==='Asesor'&&s.can('advisors.attendance_self'))add('Mi asistencia','/mi-asistencia',async()=>{const r=await coreApi.get<{fecha:string;minutos:number|null;marcaciones:{tipo:string}[]}>('/crm/asesores-fundamentos/marcaciones/mias',{cache:'no-store'});return {title:'Mi asistencia de hoy',href:'/mi-asistencia',metrics:[metric('Minutos programados',r.minutos,'Jornada actual'),metric('Marcaciones',r.marcaciones.length,'Hoy, hora de Lima')],plots:[plot('Marcaciones de hoy',group(r.marcaciones,x=>x.tipo))]};});
 if(s.role==='Administrador'&&s.can('crm.view'))add('Soporte al cliente','/mesa-ayuda',async()=>{const r=await coreApi.get<{items:{estado:string}[]}>('/gestion-soporte/tickets',{cache:'no-store'});return {title:'Soporte al cliente',href:'/mesa-ayuda',metrics:[metric('Tickets consultados',r.items.length,'Bandeja devuelta por el servicio; no es total histórico')],plots:[plot('Tickets por estado',group(r.items,x=>x.estado))]};});
 const sections=await Promise.all(jobs.map(async (j):Promise<Section|null>=>{try{return await j.run();}catch(e){
   // Una denegación del servidor no es un error de presentación: no renderizar el bloque.
   if(e instanceof ApiError&&e.status===403)return null;
   return {title:j.title,href:j.href,metrics:[],plots:[],error:'No se pudo consultar esta sección. Intenta actualizar.'};
 }}));
 return sections.filter((section):section is Section=>section!==null);
}
