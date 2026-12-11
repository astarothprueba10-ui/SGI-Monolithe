import {useEffect,useMemo,useState,type FormEvent} from 'react';
import {Link} from 'react-router-dom';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {SearchInput,Select} from '../ui/Field';
import {Coins,Users,Wallet,Percent,CalendarDays,ChevronLeft,ChevronRight} from 'lucide-react';
import {useAuth} from '../../contexts/AuthContext';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';

export type VersionEconomica={id:number;desde:string|null;hasta?:string|null;motivo:string;actor:number|null;actorNombre?:string|null;usarGeneral?:boolean;esquema?:'GENERAL'|'PERSONALIZADA'|'SUELDO_FIJO'|'SUELDO_COMISION'|'SOLO_COMISION'|'HONORARIOS_FIJOS';tasaContado?:number|null;tasaFinanciada?:number|null;sueldo?:number;moneda?:string;horario?:string;idMoneda?:number;idHorario?:number;creadoEn:string};
type Asesor={id:number;codigo:string;nombre:string;tipo:'INTERNO'|'EXTERNO';operativo:boolean;externoRegistrado:boolean;horarioActual:number|null;idTrabajador?:number|null;personalizadas?:VersionEconomica[];laborales:VersionEconomica[];comerciales:VersionEconomica[]};
type Opcion={id:number;nombre:string};
export type DatosEconomicosComerciales={motorHabilitado:boolean;politicas:VersionEconomica[];horarios:Opcion[];monedas:Opcion[];asesores:Asesor[]};
type Modo='politica'|'externo'|'personalizada';
const ruta='/crm/asesores-fundamentos';
const hoy=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const campo='mt-1 block w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
const vigenteEn=(items:VersionEconomica[]|undefined,d:string)=>items?.find(v=>v.desde&&v.desde<=d);
const siguienteDia=(d:string)=>new Date(Date.parse(d+'T12:00:00Z')+86400000).toISOString().slice(0,10);
const admiteComision=(v?:VersionEconomica)=>!!v?.esquema&&['SOLO_COMISION','SUELDO_COMISION','GENERAL','PERSONALIZADA'].includes(v.esquema);
const etiquetaLaboral=(v?:VersionEconomica)=>!v?'Sin condición vigente':v.esquema==='SOLO_COMISION'?'Solo comisión':v.esquema==='HONORARIOS_FIJOS'?'Honorarios fijos':v.esquema==='SUELDO_FIJO'?'Sueldo fijo':v.esquema==='SUELDO_COMISION'?'Sueldo + comisión':v.esquema==='PERSONALIZADA'?'Sueldo + comisión personalizada histórica':'Sueldo + comisión general';
function regla(a:Asesor,politica?:VersionEconomica){
 const laboral=vigenteEn(a.laborales,hoy()),personal=vigenteEn(a.personalizadas,hoy());
 if(a.tipo==='EXTERNO')return {laboral,tasas:vigenteEn(a.comerciales,hoy()),origen:'Tasa externa'};
 if(!laboral)return {laboral,tasas:undefined,origen:'Pendiente de condición laboral'};
 if(!admiteComision(laboral))return {laboral,tasas:undefined,origen:'No genera comisión'};
 if(personal&&!personal.usarGeneral)return {laboral,tasas:personal,origen:'Tasa personalizada'};
 if(!personal&&laboral.esquema==='PERSONALIZADA')return {laboral,tasas:laboral,origen:'Tasa personalizada histórica'};
 return {laboral,tasas:politica,origen:'Política general'};
}
const fecha=(d:string|null|undefined)=>d?d.split('-').reverse().join('/'):'Sin definir';
export function HistorialEconomicoComercial({items}:{items:VersionEconomica[]}){
 return <div className="space-y-2">{items.length===0?<p className="text-sm text-brand-500">Sin condiciones registradas.</p>:items.map(v=><div key={v.id} className="rounded-lg border border-brand-100 p-3"><div className="flex flex-wrap justify-between gap-2"><p className="text-xs font-medium text-brand-600">{v.desde?('Desde '+fecha(v.desde)+(v.hasta?' hasta '+fecha(v.hasta):'')):'Borrador inicial sin vigencia'}</p><span className="text-xs text-brand-500">Versión {v.id}</span></div><p className="mt-2 text-sm font-semibold text-brand-900">{v.usarGeneral?'Retorno a política general':v.sueldo!==undefined?new Intl.NumberFormat('es-PE',{style:'currency',currency:v.moneda??'PEN'}).format(v.sueldo)+' mensual · '+(v.horario??'Sin jornada obligatoria')+' · '+(v.esquema==='SUELDO_FIJO'?'Solo sueldo fijo':v.esquema==='SOLO_COMISION'?'Solo comisión':v.esquema==='HONORARIOS_FIJOS'?'Honorarios fijos':v.esquema==='PERSONALIZADA'?'Comisión personalizada: '+v.tasaContado+'% contado / '+v.tasaFinanciada+'% financiada':'Comisión general'):'Contado '+v.tasaContado+'% · Financiada '+v.tasaFinanciada+'%'}</p><p className="mt-1 break-words text-xs text-brand-600">{v.motivo}</p>{v.actor!==null&&<p className="mt-1 text-xs text-brand-400">Registrada por {v.actorNombre||'Responsable no disponible'} · {new Date(v.creadoEn).toLocaleDateString('es-PE')}</p>}</div>)}</div>;
}
function Editor({modo,asesor,datos,onGuardado,onCancelar}:{modo:Modo;asesor?:Asesor;datos:DatosEconomicosComerciales;onGuardado:()=>void;onCancelar:()=>void}){
 const personal=modo==='personalizada',anterior=modo==='politica'?datos.politicas[0]:personal?asesor?.personalizadas?.[0]:asesor?.comerciales[0];
 const efectiva=asesor?regla(asesor,vigenteEn(datos.politicas,hoy())).tasas:vigenteEn(datos.politicas,hoy());
 const minFecha=personal?siguienteDia(anterior?.desde&&anterior.desde>hoy()?anterior.desde:hoy()):hoy();
 const [usarGeneral,setUsarGeneral]=useState(false);
 const [desde,setDesde]=useState(personal?minFecha:''),[contado,setContado]=useState((personal?efectiva:anterior)?.tasaContado!=null?String((personal?efectiva:anterior)?.tasaContado):''),[financiada,setFinanciada]=useState((personal?efectiva:anterior)?.tasaFinanciada!=null?String((personal?efectiva:anterior)?.tasaFinanciada):''),[motivo,setMotivo]=useState(''),[guardando,setGuardando]=useState(false),[error,setError]=useState('');
 async function guardar(e:FormEvent){
  e.preventDefault();if(guardando)return;setError('');setGuardando(true);
  try{
   const url=modo==='politica'?ruta+'/politicas':ruta+'/'+asesor?.id+(personal?'/personalizada':'/externo');
   const body={idAsesor:modo==='politica'?null:asesor?.id,desde,tasaContado:personal?(usarGeneral?null:Number(contado)):contado,tasaFinanciada:personal?(usarGeneral?null:Number(financiada)):financiada,motivo:motivo.trim(),...(personal?{usarGeneral}:{})};
   await commercialMutation(0,modo==='politica'?'ASESOR_POLITICA':'ASESOR_TASAS',url,'POST',body);onGuardado();
  }catch(e){setError(e instanceof Error?e.message:'No fue posible guardar.');}finally{setGuardando(false);}
 }
 return <form onSubmit={guardar} className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/30 p-4">
  <h3 className="font-semibold text-brand-900">{personal?'Personalizar comisión del asesor':'Nueva versión de tasas'}</h3>
  <fieldset disabled={guardando} className="grid gap-3 sm:grid-cols-2">
   <label className="text-xs font-medium text-brand-700">Vigente desde<input className={campo} type="date" min={minFecha} required value={desde} onChange={e=>setDesde(e.target.value)}/></label>
   {personal&&<label className="text-xs font-medium sm:col-span-2">Origen de la comisión<Select className="mt-1" value={usarGeneral?'general':'personalizada'} onChange={e=>setUsarGeneral(e.target.value==='general')}><option value="personalizada">Tasas personalizadas</option><option value="general">Aplicar política general</option></Select></label>}
   {!(personal&&usarGeneral)&&<><label className="text-xs font-medium text-brand-700">Comisión contado (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required value={contado} onChange={e=>setContado(e.target.value)}/></label><label className="text-xs font-medium text-brand-700">Comisión financiada (%)<input className={campo} type="number" min="0" max="100" step="0.0001" required value={financiada} onChange={e=>setFinanciada(e.target.value)}/></label></>}
  <label className="text-xs font-medium text-brand-700 sm:col-span-2">Motivo / sustento<textarea className={campo} required minLength={5} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label></fieldset>
  <p className="text-xs text-brand-500">{personal?'La vigencia comienza como mínimo mañana. No cambia el sueldo, el horario ni las ventas firmadas antes de esa fecha.':'La nueva fecha debe ser posterior a las versiones existentes. No se modifican las versiones históricas ni se generan pagos.'}</p>
  {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
  <div className="flex gap-2"><Button type="submit" variant="primary" disabled={guardando}>{guardando?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" disabled={guardando} onClick={onCancelar}>Cancelar</Button></div>
 </form>;
}
export function CondicionesEconomicasPanel(){
 const {can}=useAuth();
 const [datos,setDatos]=useState<DatosEconomicosComerciales|null>(null),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[cargando,setCargando]=useState(true),[revision,setRevision]=useState(0),[seleccion,setSeleccion]=useState<number|null>(null),[modo,setModo]=useState<Modo|null>(null);
 useEffect(()=>{const abort=new AbortController();setCargando(true);setError('');void coreApi.get<DatosEconomicosComerciales>(ruta,{cache:'no-store',signal:abort.signal}).then(r=>{if(!abort.signal.aborted)setDatos(r);}).catch(e=>{if(!abort.signal.aborted){setDatos(null);setError(e instanceof Error?e.message:'No se pudo consultar.');}}).finally(()=>{if(!abort.signal.aborted)setCargando(false);});return()=>abort.abort();},[revision]);
 const comercial=can('advisors.commercial_configure');
 const independientes=(datos?.asesores??[]).filter(x=>x.operativo);
 const a=independientes.find(x=>x.id===seleccion);
 const vigente=datos?.politicas.find(v=>v.desde&&v.desde<=hoy());
 const [buscar,setBuscar]=useState(''),[tipo,setTipo]=useState('TODOS'),[pagina,setPagina]=useState(1);
 const normalizar=(v:string)=>v.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase().trim();
 const filtrados=useMemo(()=>{const palabras=normalizar(buscar).split(/\s+/).filter(Boolean);return independientes.filter(x=>(tipo==='TODOS'||x.tipo===tipo)&&palabras.every(p=>normalizar(x.nombre+' '+x.codigo).includes(p)));},[independientes,buscar,tipo]);
 const porPagina=6,totalPaginas=Math.max(1,Math.ceil(filtrados.length/porPagina)),paginaActual=Math.min(pagina,totalPaginas),visibles=filtrados.slice((paginaActual-1)*porPagina,paginaActual*porPagina);
 function filtrar(texto:string,nuevoTipo:string){if(modo!==null)return;setBuscar(texto);setTipo(nuevoTipo);setPagina(1);setSeleccion(null);setMensaje('');}
 const abrir=(m:Modo)=>{setModo(m);setMensaje('');};
 const guardado=()=>{setModo(null);setMensaje('Registro guardado correctamente. No se han modificado comisiones históricas.');setRevision(v=>v+1);};
 if(cargando)return <Card className="p-6"><p role="status" className="text-sm text-brand-500">Consultando condiciones económicas…</p></Card>;
 if(error||!datos)return <Card className="p-6"><p role="alert" className="text-sm text-rose-700">{error||'Información no disponible.'}</p><Button className="mt-3" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button></Card>;
 return <div className="space-y-4">
  {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
  <Card className="overflow-hidden p-0"><header className="flex flex-wrap items-center justify-between gap-3 border-b-4 border-accent-400 bg-brand-900 p-5 text-white"><div className="flex min-w-0 items-center gap-3"><span className="rounded-xl bg-accent-400 p-3 text-brand-950"><Coins className="h-6 w-6"/></span><div><p className="text-xs font-semibold uppercase tracking-widest text-accent-300">Configuración comercial</p><h2 className="text-lg font-semibold">Política general de comisiones</h2><p className="mt-1 text-xs text-brand-200">Precio final sin intereses · Inicial conciliada y contrato firmado · Pago quincenal</p></div></div></header>
  <div className="p-5"><div className="grid gap-3 sm:grid-cols-3">{[{k:'Contado',v:vigente?.tasaContado==null?'—':vigente.tasaContado+'%',Icon:Wallet},{k:'Financiada',v:vigente?.tasaFinanciada==null?'—':vigente.tasaFinanciada+'%',Icon:Percent},{k:'Periodicidad',v:'Quincenal',Icon:CalendarDays}].map(({k,v,Icon})=><div key={k} className="flex items-center gap-3 rounded-xl border border-brand-100 bg-brand-50 p-4"><span className="rounded-lg bg-brand-900 p-2.5 text-accent-300"><Icon className="h-5 w-5"/></span><div><p className="text-xs text-brand-600">{k}</p><p className="text-xl font-semibold text-brand-900">{v}</p></div></div>)}</div>
  <p className="mt-3 text-xs text-brand-500">Tasas vigentes hoy; consulta el historial para revisar las versiones futuras. Programar una vigencia no modifica las comisiones ya generadas.</p>
  <details className="mt-4"><summary className="cursor-pointer text-sm font-semibold">Historial de políticas</summary><div className="mt-3"><HistorialEconomicoComercial items={datos.politicas}/></div></details>
  {comercial&&<Button className="mt-4" disabled={modo!==null} onClick={()=>abrir('politica')}>Nueva política versionada</Button>}
  {modo==='politica'&&comercial&&<Editor modo={modo} datos={datos} onGuardado={guardado} onCancelar={()=>setModo(null)}/>}</div></Card>
  <Card className="overflow-hidden p-0"><header className="flex flex-wrap items-center justify-between gap-3 border-b border-accent-300 bg-brand-900 p-5 text-white"><div className="flex items-center gap-3"><span className="rounded-xl bg-accent-400 p-3 text-brand-950"><Users className="h-5 w-5"/></span><div><p className="text-xs font-semibold uppercase tracking-widest text-accent-300">Expedientes económicos</p><h2 className="text-lg font-semibold">Condiciones económicas Asesores</h2><p className="text-xs text-brand-200">Tasas comerciales e historial por asesor. Las altas de asesores, sueldos, jornadas y cambios de vínculo se gestionan únicamente en Trabajadores.</p></div></div></header><div className="p-5">
  <fieldset disabled={modo!==null} className="grid gap-3 rounded-xl border border-brand-100 bg-brand-50/60 p-3 sm:grid-cols-[minmax(0,1fr)_180px_auto] sm:items-end"><div><p className="mb-1 text-xs font-medium text-brand-700">Buscar asesor</p><SearchInput label="Buscar asesor" placeholder="Nombre, apellido o código" value={buscar} onValueChange={v=>filtrar(v,tipo)}/></div><label className="text-xs font-medium text-brand-700">Tipo de asesor<Select aria-label="Tipo de asesor" className="mt-1" value={tipo} onChange={e=>filtrar(buscar,e.target.value)}><option value="TODOS">Todos</option><option value="INTERNO">Internos</option><option value="EXTERNO">Externos</option></Select></label><Button onClick={()=>filtrar('','TODOS')} disabled={!buscar&&tipo==='TODOS'}>Limpiar filtros</Button></fieldset>
  <p role="status" className="mt-3 text-xs text-brand-600">{filtrados.length} de {independientes.length} asesores</p>
  <div className="mt-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-3">{visibles.map(x=><button key={x.id} type="button" disabled={modo!==null} aria-pressed={a?.id===x.id} onClick={()=>setSeleccion(x.id)} className={'rounded-xl border p-4 text-left transition-colors '+(a?.id===x.id?'border-accent-500 bg-accent-100/60 ring-1 ring-accent-400':'border-brand-100 bg-white hover:border-accent-400 hover:bg-brand-50/40')}><div className="flex flex-wrap items-center justify-between gap-2"><p className="text-xs font-semibold text-brand-600">{x.codigo}</p><span className={'rounded-full px-2 py-0.5 text-xs font-medium '+(x.tipo==='INTERNO'?'bg-brand-900 text-white':'bg-accent-100 text-brand-900')}>{x.tipo==='INTERNO'?'Interno':'Externo'}</span></div><p className="mt-1 font-semibold text-brand-900">{x.nombre}</p><p className="mt-2 text-xs text-brand-600">{etiquetaLaboral(regla(x,vigente).laboral)} · {regla(x,vigente).origen}</p></button>)}</div>
  {!filtrados.length&&<div className="mt-3 rounded-xl border border-brand-100 p-6 text-center text-sm text-brand-600">No se encontraron asesores que coincidan con los filtros.</div>}
  {totalPaginas>1&&<div className="mt-3 flex flex-wrap items-center justify-between gap-2"><p className="text-xs text-brand-600">Página {paginaActual} de {totalPaginas}</p><div className="flex gap-2"><Button size="sm" icon={ChevronLeft} disabled={modo!==null||paginaActual===1} onClick={()=>{setPagina(paginaActual-1);setSeleccion(null);}}>Anterior</Button><Button size="sm" iconRight={ChevronRight} disabled={modo!==null||paginaActual===totalPaginas} onClick={()=>{setPagina(paginaActual+1);setSeleccion(null);}}>Siguiente</Button></div></div>}
  {a?<div className="mt-5 space-y-3 rounded-xl border border-accent-300 bg-brand-50/40 p-4"><h3 className="font-semibold text-brand-900">{a.nombre}</h3>
  <div className="grid gap-3 sm:grid-cols-3"><div className="rounded-lg border border-brand-100 bg-white p-3"><p className="text-xs text-brand-500">Modalidad desde Trabajadores</p><p className="font-semibold">{etiquetaLaboral(regla(a,vigente).laboral)}</p>{can('hr.view')&&<Link className="text-xs underline" to="/trabajadores?tab=remuneraciones">Consultar expediente laboral</Link>}</div><div className="rounded-lg border border-brand-100 bg-white p-3"><p className="text-xs text-brand-500">Comisión contado</p><p className="text-xl font-semibold">{regla(a,vigente).tasas?.tasaContado!=null?regla(a,vigente).tasas?.tasaContado+'%':regla(a,vigente).origen==='No genera comisión'?'0%':'—'}</p><p className="text-xs">{regla(a,vigente).origen}</p></div><div className="rounded-lg border border-brand-100 bg-white p-3"><p className="text-xs text-brand-500">Comisión financiada</p><p className="text-xl font-semibold">{regla(a,vigente).tasas?.tasaFinanciada!=null?regla(a,vigente).tasas?.tasaFinanciada+'%':regla(a,vigente).origen==='No genera comisión'?'0%':'—'}</p><p className="text-xs">{regla(a,vigente).origen}</p></div></div>
  <details><summary className="cursor-pointer text-sm font-semibold">Historial de condiciones laborales (solo lectura)</summary><div className="mt-2"><HistorialEconomicoComercial items={a.laborales}/></div></details>
  <p className="text-xs text-brand-600">Historial de solo lectura. Las nuevas condiciones laborales se registran en Trabajadores.</p>
  <details open><summary className="cursor-pointer text-sm font-semibold">Historial de tasas comerciales</summary><div className="mt-2">{(a.tipo==='INTERNO'?a.personalizadas??[]:a.comerciales).length?<HistorialEconomicoComercial items={a.tipo==='INTERNO'?a.personalizadas??[]:a.comerciales}/>:<p className="text-sm text-brand-600">{regla(a,vigente).origen==='Política general'?'Aplica la política general vigente. No necesita una versión individual.':'Sin versiones individuales de tasas.'}</p>}</div></details>
  {a.tipo==='INTERNO'&&comercial&&admiteComision(regla(a,vigente).laboral)&&Array.isArray(a.personalizadas)&&<Button disabled={modo!==null} onClick={()=>abrir('personalizada')}>Personalizar comisión</Button>}
  {a.tipo==='EXTERNO'&&comercial&&a.externoRegistrado&&<Button disabled={modo!==null} onClick={()=>abrir('externo')}>Nueva versión de comisión externa</Button>}
  {(modo==='externo'&&a.tipo==='EXTERNO'&&comercial||modo==='personalizada'&&a.tipo==='INTERNO'&&comercial)&&<Editor key={a.id} modo={modo} asesor={a} datos={datos} onGuardado={guardado} onCancelar={()=>setModo(null)}/>}</div>:<p className="mt-4 text-sm text-brand-500">Selecciona un asesor para consultar sus condiciones.</p>}
  </div></Card>
 </div>;
}
