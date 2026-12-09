import {useEffect,useState,type FormEvent} from 'react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {useAuth} from '../../contexts/AuthContext';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';

type Version={id:number;desde:string|null;hasta?:string|null;motivo:string;actor:number|null;actorNombre?:string|null;esquema?:'GENERAL'|'PERSONALIZADA'|'SUELDO_FIJO';tasaContado?:number|null;tasaFinanciada?:number|null;sueldo?:number;moneda?:string;horario?:string;idMoneda?:number;idHorario?:number;creadoEn:string};
type Asesor={id:number;codigo:string;nombre:string;tipo:'INTERNO'|'EXTERNO';operativo:boolean;externoRegistrado:boolean;horarioActual:number|null;laborales:Version[];comerciales:Version[]};
type Opcion={id:number;nombre:string};
type Datos={motorHabilitado:boolean;politicas:Version[];horarios:Opcion[];monedas:Opcion[];asesores:Asesor[]};
type Modo='politica'|'laboral'|'externo'|'alta';
const ruta='/crm/asesores-fundamentos';
const hoy=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const campo='mt-1 block w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
const fecha=(d:string|null|undefined)=>d?d.split('-').reverse().join('/'):'Sin definir';
function Historial({items}:{items:Version[]}){
 return <div className="space-y-2">{items.length===0?<p className="text-sm text-brand-500">Sin condiciones registradas.</p>:items.map(v=><div key={v.id} className="rounded-lg border border-brand-100 p-3"><div className="flex flex-wrap justify-between gap-2"><p className="text-xs font-medium text-brand-600">{v.desde?('Desde '+fecha(v.desde)+(v.hasta?' hasta '+fecha(v.hasta):'')):'Borrador inicial sin vigencia'}</p><span className="text-xs text-brand-500">Versión {v.id}</span></div><p className="mt-2 text-sm font-semibold text-brand-900">{v.sueldo!==undefined?new Intl.NumberFormat('es-PE',{style:'currency',currency:v.moneda??'PEN'}).format(v.sueldo)+' mensual · '+v.horario+' · '+(v.esquema==='SUELDO_FIJO'?'Solo sueldo fijo':v.esquema==='PERSONALIZADA'?'Comisión personalizada: '+v.tasaContado+'% contado / '+v.tasaFinanciada+'% financiada':'Comisión general'):'Contado '+v.tasaContado+'% · Financiada '+v.tasaFinanciada+'%'}</p><p className="mt-1 break-words text-xs text-brand-600">{v.motivo}</p>{v.actor!==null&&<p className="mt-1 text-xs text-brand-400">Registrada por {v.actorNombre||'Responsable no disponible'} · {new Date(v.creadoEn).toLocaleDateString('es-PE')}</p>}</div>)}</div>;
}
function Editor({modo,asesor,datos,onGuardado,onCancelar}:{modo:Modo;asesor?:Asesor;datos:Datos;onGuardado:()=>void;onCancelar:()=>void}){
 const alta=modo==='alta',laboral=modo==='laboral';
 const {can}=useAuth();
 const puedeTasas=can('advisors.commercial_configure');
 const anterior=modo==='politica'?datos.politicas[0]:laboral?asesor?.laborales[0]:asesor?.comerciales[0];
 const [esquema,setEsquema]=useState<NonNullable<Version['esquema']>>(anterior?.esquema??'GENERAL');
 const [desde,setDesde]=useState(''),[sueldo,setSueldo]=useState(anterior?.sueldo!==undefined?String(anterior.sueldo):''),[moneda,setMoneda]=useState(String(anterior?.idMoneda??datos.monedas.find(x=>x.nombre==='PEN')?.id??'')),[horario,setHorario]=useState(String(anterior?.idHorario??asesor?.horarioActual??'')),[contado,setContado]=useState(anterior?.tasaContado!=null?String(anterior.tasaContado):''),[financiada,setFinanciada]=useState(anterior?.tasaFinanciada!=null?String(anterior.tasaFinanciada):''),[motivo,setMotivo]=useState(''),[persona,setPersona]=useState(''),[nombre,setNombre]=useState(''),[guardando,setGuardando]=useState(false),[error,setError]=useState('');
 async function guardar(e:FormEvent){
  e.preventDefault();if(guardando)return;setError('');setGuardando(true);
  try{
   const url=alta?ruta+'/externos':modo==='politica'?ruta+'/politicas':ruta+'/'+asesor?.id+'/'+modo;
   const body=alta?{idPersona:Number(persona),nombre:nombre.trim(),motivo:motivo.trim()}:laboral?{idAsesor:asesor?.id,tipo:'INTERNO',esquema,desde,sueldo,idMoneda:Number(moneda),idHorario:Number(horario),tasaContado:esquema==='PERSONALIZADA'?contado:null,tasaFinanciada:esquema==='PERSONALIZADA'?financiada:null,motivo:motivo.trim()}:{idAsesor:modo==='politica'?null:asesor?.id,desde,tasaContado:contado,tasaFinanciada:financiada,motivo:motivo.trim()};
   await commercialMutation(0,alta?'ASESOR_ALTA':laboral?'ASESOR_LABORAL':modo==='politica'?'ASESOR_POLITICA':'ASESOR_TASAS',url,'POST',body);onGuardado();
  }catch(e){setError(e instanceof Error?e.message:'No fue posible guardar.');}finally{setGuardando(false);}
 }
 return <form onSubmit={guardar} className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/30 p-4">
  <h3 className="font-semibold text-brand-900">{alta?'Alta externa pendiente':laboral?'Nueva versión laboral':'Nueva versión de tasas'}</h3>
  <fieldset disabled={guardando} className="grid gap-3 sm:grid-cols-2">
  {modo!=='politica'&&<label className="text-xs font-medium text-brand-700">Tipo de asesor<select className={campo} value={laboral?'INTERNO':'EXTERNO'} onChange={()=>{}} disabled><option value="INTERNO">Interno · vínculo laboral</option><option value="EXTERNO">Externo · acuerdo comercial</option></select><span className="mt-1 block text-xs text-brand-500">Según vínculo registrado. La reclasificación requiere regularizar el expediente; no modifica contratos.</span></label>}
  {laboral&&<label className="text-xs font-medium text-brand-700">Esquema de remuneración<select className={campo} value={esquema} disabled={!puedeTasas} onChange={e=>setEsquema(e.target.value as NonNullable<Version['esquema']>)}><option value="GENERAL">Sueldo fijo + comisión general</option><option value="PERSONALIZADA">Sueldo fijo + comisión personalizada</option><option value="SUELDO_FIJO">Solo sueldo fijo</option></select>{!puedeTasas&&<span className="mt-1 block text-xs text-brand-500">Los cambios de comisión requieren Gerencia.</span>}</label>}
  {laboral&&esquema==='PERSONALIZADA'&&<><label className="text-xs font-medium text-brand-700">Comisión contado (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required disabled={!puedeTasas} value={contado} onChange={e=>setContado(e.target.value)}/></label><label className="text-xs font-medium text-brand-700">Comisión financiada (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required disabled={!puedeTasas} value={financiada} onChange={e=>setFinanciada(e.target.value)}/></label></>}
  {alta?<><label className="text-xs font-medium text-brand-700">ID de persona existente<input className={campo} type="number" min="1" step="1" required value={persona} onChange={e=>setPersona(e.target.value)}/></label><label className="text-xs font-medium text-brand-700">Nombres y apellidos exactos<input className={campo} required maxLength={300} value={nombre} onChange={e=>setNombre(e.target.value)}/></label></>:<>
   <label className="text-xs font-medium text-brand-700">Vigente desde<input className={campo} type="date" min={hoy()} required value={desde} onChange={e=>setDesde(e.target.value)}/></label>
   {laboral?<><label className="text-xs font-medium text-brand-700">Sueldo mensual bruto<input className={campo} type="number" min="0.01" max="999999999999.99" step="0.01" required value={sueldo} onChange={e=>setSueldo(e.target.value)}/></label><label className="text-xs font-medium text-brand-700">Moneda<select className={campo} required value={moneda} onChange={e=>setMoneda(e.target.value)}><option value="">Seleccionar</option>{datos.monedas.map(o=><option key={o.id} value={o.id}>{o.nombre}</option>)}</select></label><label className="text-xs font-medium text-brand-700">Horario<select className={campo} required value={horario} onChange={e=>setHorario(e.target.value)}><option value="">Seleccionar</option>{datos.horarios.map(o=><option key={o.id} value={o.id}>{o.nombre}</option>)}</select></label></>:<><label className="text-xs font-medium text-brand-700">Comisión contado (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required value={contado} onChange={e=>setContado(e.target.value)}/></label><label className="text-xs font-medium text-brand-700">Comisión financiada (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required value={financiada} onChange={e=>setFinanciada(e.target.value)}/></label></>}
  </>}
  <label className="text-xs font-medium text-brand-700 sm:col-span-2">Motivo / sustento<textarea className={campo} required minLength={5} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label></fieldset>
  <p className="text-xs text-brand-500">{alta?'Se reutiliza la identidad existente; no se crea un trabajador ni se habilitan ventas.':'La nueva fecha debe ser posterior a las versiones existentes. No se modifican las versiones históricas ni se generan pagos.'}</p>
  {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
  <div className="flex gap-2"><Button type="submit" variant="primary" disabled={guardando}>{guardando?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" disabled={guardando} onClick={onCancelar}>Cancelar</Button></div>
 </form>;
}
export function CondicionesEconomicasPanel(){
 const {can}=useAuth();
 const [datos,setDatos]=useState<Datos|null>(null),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[cargando,setCargando]=useState(true),[revision,setRevision]=useState(0),[seleccion,setSeleccion]=useState<number|null>(null),[modo,setModo]=useState<Modo|null>(null);
 useEffect(()=>{const abort=new AbortController();setCargando(true);setError('');void coreApi.get<Datos>(ruta,{cache:'no-store',signal:abort.signal}).then(r=>{if(!abort.signal.aborted)setDatos(r);}).catch(e=>{if(!abort.signal.aborted){setDatos(null);setError(e instanceof Error?e.message:'No se pudo consultar.');}}).finally(()=>{if(!abort.signal.aborted)setCargando(false);});return()=>abort.abort();},[revision]);
 const comercial=can('advisors.commercial_configure'),laboral=can('advisors.labor_configure');
 const a=datos?.asesores.find(x=>x.id===seleccion);
 const abrir=(m:Modo)=>{setModo(m);setMensaje('');};
 const guardado=()=>{setModo(null);setMensaje('Registro guardado correctamente. No se han modificado comisiones históricas.');setRevision(v=>v+1);};
 if(cargando)return <Card className="p-6"><p role="status" className="text-sm text-brand-500">Consultando condiciones económicas…</p></Card>;
 if(error||!datos)return <Card className="p-6"><p role="alert" className="text-sm text-rose-700">{error||'Información no disponible.'}</p><Button className="mt-3" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button></Card>;
 return <div className="space-y-4">
  {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
  <Card className="p-5"><div className="flex flex-wrap justify-between gap-3"><div><h2 className="font-semibold text-brand-900">Política económica interna</h2><p className="mt-1 text-sm text-brand-600">Precio final sin intereses · Inicial conciliada y contrato firmado · Pago quincenal</p></div><span className={'rounded-full px-3 py-1 text-xs font-semibold '+(datos.motorHabilitado?'bg-emerald-50 text-emerald-700':'bg-amber-50 text-amber-800')}>{datos.motorHabilitado?'Motor habilitado':'Motor deshabilitado'}</span></div>
  <div className="mt-4 grid gap-3 sm:grid-cols-3">{[['Contado',(datos.politicas[0]?.tasaContado??'—')+'%'],['Financiada',(datos.politicas[0]?.tasaFinanciada??'—')+'%'],['Periodicidad','Quincenal']].map(([k,v])=><div key={k} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-500">{k}</p><p className="text-xl font-semibold text-brand-900">{v}</p></div>)}</div>
  <p className="mt-3 text-xs text-brand-500">Últimas tasas registradas. Programar una vigencia no modifica las comisiones ya generadas.</p>
  <details className="mt-4"><summary className="cursor-pointer text-sm font-semibold">Historial de políticas</summary><div className="mt-3"><Historial items={datos.politicas}/></div></details>
  {comercial&&<Button className="mt-4" disabled={modo!==null} onClick={()=>abrir('politica')}>Nueva política versionada</Button>}
  {modo==='politica'&&comercial&&<Editor modo={modo} datos={datos} onGuardado={guardado} onCancelar={()=>setModo(null)}/>}</Card>
  <Card className="p-5"><div className="flex flex-wrap items-center justify-between gap-3"><h2 className="font-semibold text-brand-900">Condiciones por asesor</h2>{comercial&&<Button disabled={modo!==null} onClick={()=>abrir('alta')}>Registrar externo</Button>}</div>
  {modo==='alta'&&comercial&&<Editor modo={modo} datos={datos} onGuardado={guardado} onCancelar={()=>setModo(null)}/>}
  <div className="mt-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-3">{datos.asesores.map(x=><button key={x.id} type="button" disabled={modo!==null} aria-pressed={a?.id===x.id} onClick={()=>setSeleccion(x.id)} className={'rounded-xl border p-4 text-left '+(a?.id===x.id?'border-brand-700 bg-brand-50':'border-brand-100 hover:bg-brand-50/40')}><p className="text-xs text-brand-500">{x.codigo} · {x.tipo}</p><p className="mt-1 font-semibold text-brand-900">{x.nombre}</p><p className="mt-1 text-xs text-brand-600">{x.operativo?'Operativo':x.externoRegistrado?'Alta pendiente de habilitación':'Histórico'} · {x.laborales.length+x.comerciales.length} versiones</p></button>)}</div>
  {a?<div className="mt-5 border-t border-brand-100 pt-4"><h3 className="font-semibold text-brand-900">{a.nombre}</h3><p className="mt-1 text-xs text-brand-500">Historial de condiciones {a.tipo==='INTERNO'?'laborales':'comerciales'}</p><div className="mt-3"><Historial items={a.tipo==='INTERNO'?a.laborales:a.comerciales}/></div>
  {((a.tipo==='INTERNO'&&laboral&&a.operativo)||(a.tipo==='EXTERNO'&&comercial&&a.externoRegistrado))&&<Button className="mt-4" disabled={modo!==null} onClick={()=>abrir(a.tipo==='INTERNO'?'laboral':'externo')}>Nueva condición económica</Button>}
  {((modo==='laboral'&&a.tipo==='INTERNO'&&laboral)||(modo==='externo'&&a.tipo==='EXTERNO'&&comercial))&&<Editor key={a.id} modo={modo} asesor={a} datos={datos} onGuardado={guardado} onCancelar={()=>setModo(null)}/>}</div>:<p className="mt-4 text-sm text-brand-500">Selecciona un asesor para consultar sus condiciones.</p>}
  </Card>
 </div>;
}
