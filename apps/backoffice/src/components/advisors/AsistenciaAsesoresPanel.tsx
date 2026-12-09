import {useEffect,useState,type FormEvent} from 'react';
import {CalendarDays,Clock,RefreshCw} from 'lucide-react';
import {ControlMarcacionesPanel} from './ControlMarcacionesPanel';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation,type CommercialAction} from '../../services/commercialMfaService';

type Jornada={id:number;desde:string;minutos:number[];divisor:number;idCondicion:number;motivo:string;responsable:string|null};
type Asesor={id:number;nombre:string;codigo:string;condicionDesde:string|null;idCondicion:number|null;horario:string|null;jornadas:Jornada[]};
type Estado='PRESENTE'|'FALTA_PENDIENTE'|'JUSTIFICADA'|'INJUSTIFICADA'|'EXCLUIDA';
type Evento={version:number;evento:string;estado:Estado;motivo:string;descuento:number;responsable:string|null;fecha:string};
type Registro={id:number;idAsesor:number;asesor:string;fecha:string;estado:Estado;minutos:number;sueldo:number;moneda:string;divisor:number;motivo:string;justificacion:string|null;descuento:number;version:number;responsable:string|null;historial:Evento[]};
type Datos={asesores:Asesor[];registros:Registro[]};
const estados:Record<Estado,string>={PRESENTE:'Presente',FALTA_PENDIENTE:'Falta por evaluar',JUSTIFICADA:'Justificada',INJUSTIFICADA:'No justificada',EXCLUIDA:'Día excluido'};
const dias=['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'];
const ruta='/crm/asesores-fundamentos/asistencia';
const hoy=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const campo='mt-1 w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
const moneda=(n:number,c:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:c}).format(n);
const fecha=(s:string)=>s.split('-').reverse().join('/');
const horas=(n:number)=>Math.floor(n/60)+' h '+n%60+' min';
function Editor({tipo,asesor,registro,onCancelar,onGuardado}:{tipo:'jornada'|'registrar'|'decidir';asesor?:Asesor;registro?:Registro;onCancelar:()=>void;onGuardado:()=>void}){
 const [dia,setDia]=useState(hoy),[mins,setMins]=useState<string[]>(()=>asesor?.jornadas[0]?.minutos.map(String)??Array(7).fill('')),[divisor,setDivisor]=useState(asesor?.jornadas[0]?String(asesor.jornadas[0].divisor):''),[estado,setEstado]=useState<Estado>(tipo==='decidir'&&registro?.estado==='FALTA_PENDIENTE'?'JUSTIFICADA':'PRESENTE'),[motivo,setMotivo]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 const total=mins.reduce((n,v)=>n+(Number(v)||0),0);
 const jornada=asesor?.jornadas.find(j=>j.desde<=dia);
 const disponible=jornada&&jornada.minutos[(new Date(dia+'T12:00:00Z').getUTCDay()+6)%7]>0;
 const opciones:Estado[]=tipo==='decidir'&&registro?.estado==='FALTA_PENDIENTE'?['JUSTIFICADA','INJUSTIFICADA','PRESENTE','EXCLUIDA']:['PRESENTE','FALTA_PENDIENTE','EXCLUIDA'];
 async function guardar(e:FormEvent){
  e.preventDefault();if(busy)return;setBusy(true);setError('');
  try{
   let action:CommercialAction,body:Record<string,unknown>;
   if(tipo==='jornada'){action='ASESOR_JORNADA';body={idAsesor:asesor?.id,desde:dia,minutos:mins.map(Number),divisor:Number(divisor),motivo:motivo.trim()};}
   else if(tipo==='registrar'){action='ASESOR_ASISTENCIA';body={idAsesor:asesor?.id,fecha:dia,estado,motivo:motivo.trim()};}
   else{action='ASESOR_JUSTIFICAR';body={idAsistencia:registro?.id,version:registro?.version,estado,motivo:motivo.trim()};}
   await commercialMutation(0,action,ruta+'/'+tipo,'POST',body);onGuardado();
  }catch(e){setError(e instanceof Error?e.message:'No se pudo guardar.');}finally{setBusy(false);}
 }
 return <form onSubmit={guardar} className="mt-4 space-y-4 rounded-xl border border-brand-200 bg-brand-50/30 p-4">
  <h3 className="font-semibold text-brand-900">{tipo==='jornada'?'Nueva jornada semanal':tipo==='registrar'?'Registrar asistencia':'Evaluar / rectificar asistencia'} · {asesor?.nombre??registro?.asesor}</h3>
  <fieldset disabled={busy} className="space-y-3">
  {tipo!=='decidir'&&<label className="block text-xs font-medium">Fecha {tipo==='jornada'?'de vigencia':'de asistencia'}<input type="date" className={campo} required value={dia} min={tipo==='jornada'?hoy():undefined} max={tipo==='registrar'?hoy():undefined} onChange={e=>setDia(e.target.value)}/></label>}
  {tipo==='jornada'?<>
   <p className="text-sm text-brand-600">Modalidad del expediente: {asesor?.horario??'Sin condición vigente'}. Registra minutos efectivos de trabajo por día, sin descansos. Escribe 0 para días de descanso.</p>
   <div className="grid gap-2 sm:grid-cols-4 lg:grid-cols-7">{dias.map((d,i)=><label key={d} className="text-xs font-medium">{d}<input type="number" className={campo} required min="0" max="720" step="1" value={mins[i]} onChange={e=>setMins(prev=>prev.map((x,j)=>j===i?e.target.value:x))}/></label>)}</div>
   <p className="text-sm font-semibold">Jornada semanal: {horas(total)}</p>
   <label className="block text-xs font-medium">Divisor diario de sueldo autorizado<input type="number" className={campo} min="1" max="31" step="1" required value={divisor} onChange={e=>setDivisor(e.target.value)}/></label>
   <p className="text-xs text-brand-600">Debe corresponder al régimen laboral y al criterio aprobado por RRHH/Gerencia. No se impone un divisor por defecto. El cálculo es una propuesta, no una retención.</p>
  </>:<>
   {tipo==='registrar'&&!disponible&&<p role="status" className="text-sm text-amber-800">No hay una jornada programada para esta fecha o es día de descanso.</p>}
   {registro&&<p className="text-sm text-brand-600">{fecha(registro.fecha)} · {estados[registro.estado]} · {horas(registro.minutos)} programados</p>}
   <label className="block text-xs font-medium">Estado<select className={campo} value={estado} onChange={e=>setEstado(e.target.value as Estado)}>{opciones.filter(x=>x!==registro?.estado).map(x=><option key={x} value={x}>{estados[x]}</option>)}</select></label>
   {tipo==='decidir'&&estado==='INJUSTIFICADA'&&registro&&<p className="text-sm font-semibold text-amber-800">Descuento propuesto: {moneda(registro.sueldo/registro.divisor,registro.moneda)}. Se aplicará únicamente tras validación de la liquidación.</p>}
   <p className="text-xs text-brand-600">Las faltas requieren evaluación. Los feriados, licencias y otros días no exigibles deben registrarse como excluidos cuando corresponda.</p>
  </>}
  <label className="block text-xs font-medium">Motivo / sustento<textarea className={campo} required minLength={tipo==='registrar'?5:10} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label>
  </fieldset>
  {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
  <div className="flex gap-2"><Button type="submit" variant="primary" disabled={busy||(tipo==='registrar'&&!disponible)||(tipo==='jornada'&&(total<=0||total>2880))||(tipo==='decidir'&&estado===registro?.estado)}>{busy?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" onClick={onCancelar} disabled={busy}>Cancelar</Button></div>
 </form>;
}
export function AsistenciaAsesoresPanel(){
 const [datos,setDatos]=useState<Datos|null>(null),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[rev,setRev]=useState(0),[desde,setDesde]=useState(()=>hoy().slice(0,7)+'-01'),[hasta,setHasta]=useState(hoy),[asesor,setAsesor]=useState<number|null>(null),[filtro,setFiltro]=useState('TODOS'),[editor,setEditor]=useState<'jornada'|'registrar'|'decidir'|null>(null),[registro,setRegistro]=useState<Registro|undefined>();
 useEffect(()=>{const abort=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(ruta+'?desde='+encodeURIComponent(desde)+'&hasta='+encodeURIComponent(hasta),{cache:'no-store',signal:abort.signal}).then(r=>{if(!abort.signal.aborted)setDatos(r);}).catch(e=>{if(!abort.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar asistencia.');});return()=>abort.abort();},[desde,hasta,rev]);
 const a=datos?.asesores.find(x=>x.id===asesor);
 const registros=(datos?.registros??[]).filter(r=>asesor===null||r.idAsesor===asesor);
 const visibles=registros.filter(r=>filtro==='TODOS'||r.estado===filtro);
 const descuentos=new Map<string,number>();for(const r of registros)if(r.estado==='INJUSTIFICADA')descuentos.set(r.moneda,(descuentos.get(r.moneda)??0)+r.descuento);
 const cerrar=()=>{setEditor(null);setRegistro(undefined);};
 const guardado=()=>{cerrar();setMensaje('Registro guardado. No se ha aplicado ningún descuento ni egreso.');setRev(v=>v+1);};
 return <div className="space-y-4">
 {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
 <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold text-brand-900"><Clock className="h-5 w-5"/>Jornadas y asistencia</h2><p className="mt-1 text-sm text-brand-600">Control administrativo de asistencia interna. RRHH configura la jornada y registra o evalúa incidencias.</p></div><Button icon={RefreshCw} disabled={editor!==null} onClick={()=>setRev(v=>v+1)}>Actualizar</Button></div>
 {error?<p role="alert" className="mt-4 text-sm text-rose-700">{error}</p>:datos===null?<p role="status" className="mt-4 text-sm text-brand-500">Consultando asistencia…</p>:<div className="mt-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-3">{datos.asesores.map(x=><button type="button" key={x.id} disabled={editor!==null} aria-pressed={asesor===x.id} onClick={()=>setAsesor(x.id)} className={'rounded-xl border p-4 text-left '+(asesor===x.id?'border-brand-700 bg-brand-50':'border-brand-100')}><p className="text-xs text-brand-500">{x.codigo} · {x.horario??'Sin condición'}</p><p className="font-semibold text-brand-900">{x.nombre}</p><p className="text-xs text-brand-600">{x.jornadas.some(j=>j.desde<=hoy()&&j.idCondicion===x.idCondicion)?'Jornada configurada':'Jornada pendiente de configurar'}</p></button>)}</div>}
 {a&&<div className="mt-4 border-t border-brand-100 pt-4"><h3 className="font-semibold">{a.nombre}</h3><div className="mt-2 flex flex-wrap gap-2"><Button disabled={editor!==null||a.idCondicion===null} onClick={()=>setEditor('jornada')}>Nueva jornada</Button><Button disabled={editor!==null||!a.jornadas.length} onClick={()=>setEditor('registrar')}>Registrar asistencia manual</Button><Button disabled={editor!==null} onClick={()=>setAsesor(null)}>Todos los asesores</Button></div>
 {!a.jornadas.length&&<p className="mt-3 text-sm text-amber-800">Primero configura y autoriza una jornada semanal para habilitar el registro manual. La marcación por el propio asesor aún no está disponible.</p>}
 <details className="mt-3"><summary className="cursor-pointer text-sm font-medium">Historial de jornadas</summary>{a.jornadas.map(j=><div key={j.id} className="mt-2 rounded-lg border border-brand-100 p-3"><p className="text-sm font-semibold">Desde {fecha(j.desde)} · {horas(j.minutos.reduce((n,v)=>n+v,0))} semanales</p><p className="text-xs">{j.minutos.map((v,i)=>dias[i]+': '+horas(v)).join(' · ')}</p><p className="text-xs text-brand-500">Divisor {j.divisor} · {j.motivo} · {j.responsable??'Responsable no disponible'}</p></div>)}{!a.jornadas.length&&<p className="mt-2 text-sm text-brand-500">Sin jornadas registradas.</p>}</details></div>}
 {editor&&<Editor key={editor+'-'+(registro?.id??a?.id)} tipo={editor} asesor={a} registro={registro} onCancelar={cerrar} onGuardado={guardado}/>}
 </Card>
 <Card className="p-5"><h2 className="flex items-center gap-2 font-semibold"><CalendarDays className="h-5 w-5"/>Historial de asistencia</h2>
 <div className="mt-3 grid gap-3 sm:grid-cols-3"><label className="text-xs font-medium">Desde<input className={campo} type="date" value={desde} disabled={editor!==null} onChange={e=>{if(e.target.value)setDesde(e.target.value);}}/></label><label className="text-xs font-medium">Hasta<input className={campo} type="date" value={hasta} disabled={editor!==null} onChange={e=>{if(e.target.value)setHasta(e.target.value);}}/></label><label className="text-xs font-medium">Estado<select className={campo} value={filtro} disabled={editor!==null} onChange={e=>setFiltro(e.target.value)}><option value="TODOS">Todos</option>{Object.entries(estados).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label></div>
 <div className="mt-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-4">{[['Presentes','PRESENTE'],['Faltas por evaluar','FALTA_PENDIENTE'],['Justificadas','JUSTIFICADA'],['No justificadas','INJUSTIFICADA']].map(([label,k])=><div key={k} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-600">{label}</p><p className="text-xl font-semibold">{datos?registros.filter(r=>r.estado===k).length:'—'}</p></div>)}</div>
 <p className="mt-3 text-sm font-semibold">Descuentos propuestos: {datos?(descuentos.size?[...descuentos].map(([m,n])=>moneda(n,m)).join(' · '):'Sin descuentos'):'—'}</p>
 {error?<p role="alert" className="mt-4 text-sm text-rose-700">{error}</p>:datos===null?<p className="mt-4 text-sm text-brand-500">Cargando…</p>:visibles.length===0?<p className="mt-4 rounded-lg border border-brand-100 p-6 text-center text-sm text-brand-500">No hay registros en este periodo.</p>:<div className="mt-4 space-y-2">{visibles.map(r=><div key={r.id} className="rounded-lg border border-brand-100 p-3"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">{r.asesor} · {fecha(r.fecha)}</p><p className="text-xs text-brand-600">{estados[r.estado]} · {horas(r.minutos)} · {r.responsable??'Responsable no disponible'}</p></div><p className="font-semibold">{moneda(r.descuento,r.moneda)}</p></div><p className="mt-1 text-sm">{r.justificacion??r.motivo}</p><details className="mt-2"><summary className="cursor-pointer text-xs">Historial de cambios</summary>{r.historial.map(e=><p key={e.version} className="mt-1 text-xs text-brand-600">{e.evento} · {estados[e.estado]} · {e.motivo} · {e.responsable??'Sistema'} · {new Date(e.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'})}</p>)}</details><Button className="mt-2" size="sm" disabled={editor!==null} onClick={()=>{setRegistro(r);setEditor('decidir');}}>{r.estado==='FALTA_PENDIENTE'?'Evaluar falta':'Rectificar registro'}</Button></div>)}</div>}
 </Card><ControlMarcacionesPanel onCambio={()=>setRev(v=>v+1)}/></div>;
}
