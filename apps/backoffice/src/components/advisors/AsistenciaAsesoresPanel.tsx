import {useEffect,useState,type FormEvent} from 'react';
import {Link} from 'react-router-dom';
import {CalendarDays,Clock,RefreshCw,Search} from 'lucide-react';
import {ControlMarcacionesPanel} from './ControlMarcacionesPanel';
import {SelectorHora} from './SelectorHora';
import {aMin,mostrarHora,errorHorario,horarioInicial,semanaInicial,aplicarBase,resumenSemana,jornadaReferencia,referenciasGlobales,type Dia} from '../../utils/horarioAsesores';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation,type CommercialAction} from '../../services/commercialMfaService';

type Jornada={id:number;desde:string;minutos:number[];origen?:'GLOBAL'|'INDIVIDUAL';revisiones?:{id:number;fecha:string;responsable:string|null;datos:{origen:string;minutos:number[];entradas:number[]|null;salidas:number[]|null;pausas:number[]|null;divisor_dias:number;motivo:string}}[];entradas?:number[]|null;salidas?:number[]|null;pausas?:number[]|null;divisor:number;idCondicion:number;motivo:string;responsable:string|null};
type Asesor={id:number;nombre:string;codigo:string;condicionDesde:string|null;idCondicion:number|null;horario:string|null;jornadas:Jornada[]};
type Estado='PRESENTE'|'FALTA_PENDIENTE'|'JUSTIFICADA'|'INJUSTIFICADA'|'EXCLUIDA';
type Evento={version:number;evento:string;estado:Estado;motivo:string;descuento:number;responsable:string|null;fecha:string};
type Registro={id:number;idTrabajador:number;asesor:string;fecha:string;estado:Estado;minutos:number;sueldo:number;moneda:string;divisor:number;motivo:string;justificacion:string|null;descuento:number;version:number;responsable:string|null;historial:Evento[]};
type Datos={trabajadores:Asesor[];registros:Registro[]};
const estados:Record<Estado,string>={PRESENTE:'Presente',FALTA_PENDIENTE:'Falta por evaluar',JUSTIFICADA:'Justificada',INJUSTIFICADA:'No justificada',EXCLUIDA:'Día excluido'};
const dias=['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'];
const ruta='/crm/asesores-fundamentos/rrhh-asistencia';
const hoy=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const campo='mt-1 w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
const moneda=(n:number,c:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:c}).format(n);
const fecha=(s:string)=>s.split('-').reverse().join('/');
const horas=(n:number)=>Math.floor(n/60)+' h '+n%60+' min';
function Editor({tipo,asesor,asesores,registro,onCancelar,onGuardado}:{tipo:'jornada'|'global'|'decidir';asesor?:Asesor;asesores:Asesor[];registro?:Registro;onCancelar:()=>void;onGuardado:(mensaje?:string)=>void}){
 const global=tipo==='global',configura=tipo!=='decidir';
 const opcionesIniciales=global?referenciasGlobales(asesores,'',hoy()):[];
 const referenciaInicial=global?(opcionesIniciales.length===1?opcionesIniciales[0]:undefined):jornadaReferencia(asesor);
 const inicial=horarioInicial(referenciaInicial);
 const [modalidad,setModalidad]=useState(''),[excluidos,setExcluidos]=useState<number[]>([]),[dia,setDia]=useState(()=>referenciaInicial&&referenciaInicial.desde>hoy()?referenciaInicial.desde:hoy()),[referenciaId,setReferenciaId]=useState<number|null>(referenciaInicial?.id??null),[diasConfig,setDiasConfig]=useState<Dia[]>(()=>semanaInicial(referenciaInicial)),[entrada,setEntrada]=useState(inicial.entrada),[salida,setSalida]=useState(inicial.salida),[pausa,setPausa]=useState(inicial.pausa),[divisor,setDivisor]=useState(referenciaInicial?String(referenciaInicial.divisor):''),[estado,setEstado]=useState<Estado>(tipo==='decidir'&&registro?.estado==='FALTA_PENDIENTE'?'JUSTIFICADA':'PRESENTE'),[motivo,setMotivo]=useState(''),[error,setError]=useState(''),[busy,setBusy]=useState(false);
 const patron={entrada,salida,pausa},errorBase=errorHorario(patron);
 const semana=aplicarBase(diasConfig,patron);
 const {minutos:mins,total,incompletos,error:errorSemana}=resumenSemana(semana),semanaValida=!errorSemana;
 const divisorValido=divisor.trim()!==''&&Number.isInteger(Number(divisor))&&Number(divisor)>=1&&Number(divisor)<=31;
 const editarDia=(i:number,cambio:Partial<Dia>)=>setDiasConfig(prev=>prev.map((d,k)=>k===i?{...semana[k],...cambio,personalizado:true}:d));
 const activarDia=(i:number,activo:boolean)=>setDiasConfig(prev=>prev.map((d,k)=>k===i?{...d,activo}:d));
 const usarBase=(i:number)=>setDiasConfig(prev=>prev.map((d,k)=>k===i?{...d,personalizado:false}:d));
 const elegirDias=(n:number)=>setDiasConfig(prev=>prev.map((d,i)=>({...d,activo:i<n})));
 function aplicar(){if(!errorBase)setDiasConfig(prev=>prev.map(d=>d.activo?{...d,personalizado:false}:d));}
 const modalidades=[...new Set(asesores.map(x=>x.horario).filter((x):x is string=>!!x))].sort();
 const referencias=global?referenciasGlobales(asesores,modalidad,hoy()):[];
 const referencia=global?referencias.find(j=>j.id===referenciaId):referenciaInicial;
 function cargarReferencia(j?:Jornada){
  const base=horarioInicial(j);setReferenciaId(j?.id??null);setDiasConfig(semanaInicial(j));setEntrada(base.entrada);setSalida(base.salida);setPausa(base.pausa);setDivisor(j?String(j.divisor):'');if(global)setDia(j&&j.desde>hoy()?j.desde:hoy());setMotivo('');setError('');
 }
 function cambiarModalidad(m:string){
  setModalidad(m);setExcluidos([]);const opciones=referenciasGlobales(asesores,m,hoy());cargarReferencia(opciones.length===1?opciones[0]:undefined);
 }
 const grupo=asesores.filter(x=>!modalidad||x.horario===modalidad);
 const motivoExclusion=(x:Asesor)=>!x.idCondicion?'Sin condición laboral vigente':x.jornadas.some(j=>j.desde>dia)?'Tiene una jornada futura':x.jornadas.find(j=>j.desde<=dia)?.origen!=='GLOBAL'&&x.jornadas.some(j=>j.desde<=dia)?'Horario individual protegido':null;
 const elegibles=grupo.filter(x=>!motivoExclusion(x));
 const destino=elegibles.filter(x=>!excluidos.includes(x.id));
 const modalidadesDestino=new Set(destino.map(x=>x.horario)).size;
 const datosValidos=!configura||(semanaValida&&divisorValido&&dia>=hoy()&&(!global?!!asesor?.id:destino.length>0&&destino.length<=500&&(referencias.length<=1||referenciaId!==null)));
 const opciones:Estado[]=tipo==='decidir'&&registro?.estado==='FALTA_PENDIENTE'?['JUSTIFICADA','INJUSTIFICADA','PRESENTE','EXCLUIDA']:['PRESENTE','FALTA_PENDIENTE','EXCLUIDA'];
 async function guardar(e:FormEvent){
  e.preventDefault();if(busy||!datosValidos||motivo.trim().length<10||motivo.trim().length>500)return;setBusy(true);setError('');
  try{
   let action:CommercialAction,body:Record<string,unknown>;
   if(configura){action='ASESOR_JORNADA';body={...(global?{idsTrabajadores:destino.map(x=>x.id)}:{idTrabajador:asesor?.id}),desde:dia,minutos:mins,entradas:semana.map(d=>d.activo?aMin(d.entrada):-1),salidas:semana.map(d=>d.activo?aMin(d.salida):-1),pausas:semana.map(d=>d.activo?Number(d.pausa):0),divisor:Number(divisor),motivo:motivo.trim()};}
   else{action='ASESOR_JUSTIFICAR';body={idAsistencia:registro?.id,version:registro?.version,estado,motivo:motivo.trim()};}
   const r=await commercialMutation<{cantidad?:number}>(0,action,ruta+'/'+(global?'jornada-global':tipo),'POST',body);onGuardado(global?'Horario general aplicado a '+(r.cantidad??destino.length)+' trabajadores. No se han generado descuentos ni egresos.':undefined);
  }catch(e){setError(e instanceof Error?e.message:'No se pudo guardar.');}finally{setBusy(false);}
 }
 return <form onSubmit={guardar} className="mt-4 space-y-4 rounded-xl border border-brand-200 bg-brand-50/30 p-4">
  <h3 className="font-semibold text-brand-900">{global?'Configurar horario general':tipo==='jornada'?'Personalizar horario · '+asesor?.nombre:'Evaluar / rectificar asistencia · '+registro?.asesor}</h3>
  <fieldset disabled={busy} className="space-y-3">
  {configura&&<label className="block text-xs font-medium">Fecha de vigencia<input type="date" className={campo} required value={dia} min={hoy()} onChange={e=>setDia(e.target.value)}/></label>}
  {global&&<div className="space-y-3 rounded-xl border border-brand-100 bg-white p-4">
   <div className="flex flex-wrap items-start justify-between gap-2"><div><h4 className="font-semibold">Trabajadores destinatarios</h4><p className="text-xs text-brand-600">El horario se aplica en una sola operación. Las jornadas individuales se conservan.</p></div><span className="rounded-full bg-brand-50 px-3 py-1 text-sm font-semibold">{destino.length} seleccionados</span></div>
   <label className="block text-xs font-medium">Modalidad<select className={campo} value={modalidad} onChange={e=>cambiarModalidad(e.target.value)}><option value="">Todos los trabajadores sujetos a jornada</option>{modalidades.map(m=><option key={m} value={m}>{m}</option>)}</select></label>
   <p className="text-xs text-brand-500">Al cambiar de modalidad se carga el horario guardado del grupo y se reemplaza el borrador actual.</p>
   {referencias.length>1&&<label className="block text-xs font-medium">Horario guardado de referencia<select className={campo} value={referenciaId??''} onChange={e=>cargarReferencia(referencias.find(j=>j.id===Number(e.target.value)))}><option value="">Selecciona el horario que deseas utilizar</option>{referencias.map(j=>{const h=horarioInicial(j);return <option key={j.id} value={j.id}>{mostrarHora(aMin(h.entrada))} – {mostrarHora(aMin(h.salida))} · {horas(j.minutos.reduce((a,b)=>a+b,0))} semanales · divisor {j.divisor} · desde {fecha(j.desde)} · #{j.id}</option>})}</select><span className="mt-1 block text-xs text-amber-800">Existen distintos horarios generales. Selecciona una modalidad o una referencia; solo se actualizarán los destinatarios seleccionados.</span></label>}
   <div className="flex flex-wrap gap-2"><Button type="button" onClick={()=>setExcluidos([])}>Seleccionar elegibles</Button><Button type="button" onClick={()=>setExcluidos(elegibles.map(x=>x.id))}>Limpiar selección</Button></div>
   <div className="max-h-48 divide-y divide-brand-100 overflow-y-auto rounded-lg border border-brand-100">{grupo.map(x=>{const motivo=motivoExclusion(x);return <label key={x.id} className="flex items-center gap-3 p-2 text-sm"><input type="checkbox" disabled={!!motivo} checked={!motivo&&!excluidos.includes(x.id)} onChange={e=>setExcluidos(prev=>e.target.checked?prev.filter(id=>id!==x.id):[...prev,x.id])}/><div className="min-w-0 flex-1"><p className="font-medium">{x.nombre}</p><p className="text-xs text-brand-500">{x.codigo} · {x.horario??'Sin modalidad'}</p></div>{motivo&&<span className="text-xs text-amber-800">{motivo}</span>}</label>})}{!grupo.length&&<p className="p-3 text-sm text-brand-500">No hay asesores en esta modalidad.</p>}</div>
   {modalidadesDestino>1&&<p className="text-sm text-amber-800">Se aplicarán las mismas horas y divisor a distintas modalidades. Verifica que sean compatibles con sus condiciones laborales.</p>}
   <p className="text-xs text-brand-600">Los cambios con marcaciones o asistencia registrada se rechazan sin aplicar cambios parciales. Puedes elegir otra fecha o excluir al trabajador afectado.</p>
  </div>}
  {configura?<>
   {referencia&&<div className="rounded-lg border border-emerald-100 bg-emerald-50 p-3 text-sm text-emerald-800"><p className="font-semibold">Horario guardado cargado</p><p>Vigencia original: {fecha(referencia.desde)} · {referencia.origen==='GLOBAL'?'General':'Individual'}. Modifica lo necesario y registra un nuevo sustento. La fecha de vigencia de los cambios no puede ser retroactiva.</p><Button className="mt-2" type="button" size="sm" onClick={()=>cargarReferencia(referencia)}>Restablecer horario guardado</Button></div>}
   <div className="rounded-xl border border-brand-100 bg-white p-4">
    <p className="text-xs font-semibold uppercase tracking-wide text-brand-500">Horario base · {global?(modalidad||'Todas las modalidades'):(asesor?.horario??'Sin condición vigente')}</p>
    <p className="mt-1 text-sm text-brand-600">Selecciona horas, minutos y AM/PM. El horario base se aplica automáticamente a los días laborables; puedes personalizar cada día sin afectar los demás. Ambas marcaciones son necesarias.</p>
    <div className="mt-3 grid gap-3 sm:grid-cols-3">
      <SelectorHora etiqueta="Hora de entrada" valor={entrada} onChange={setEntrada}/>
      <SelectorHora etiqueta="Hora de salida" valor={salida} onChange={setSalida} periodo="PM"/>
      <label className="text-xs font-medium">Descanso no laborado (min)<input type="number" min="0" max="719" className={campo} value={pausa} onChange={e=>setPausa(e.target.value)}/></label>
    </div>
    <div className="mt-3 rounded-lg bg-brand-50 p-3 text-sm" aria-live="polite">{errorBase?<p className="text-brand-600">{errorBase}</p>:<p className="font-semibold text-brand-900">Horario base: {mostrarHora(aMin(entrada))} – {mostrarHora(aMin(salida))} · {horas(aMin(salida)-aMin(entrada)-Number(pausa))} efectivas al día</p>}</div>
    <div className="mt-3 flex flex-wrap gap-2"><Button type="button" variant="primary" disabled={!!errorBase} onClick={aplicar}>Aplicar a días laborables</Button><Button type="button" onClick={()=>elegirDias(5)}>Lunes a viernes</Button><Button type="button" onClick={()=>elegirDias(6)}>Lunes a sábado</Button><Button type="button" onClick={()=>elegirDias(7)}>Todos los días</Button></div>
    {semana.some(d=>d.activo&&d.personalizado)&&<p className="mt-2 text-xs text-amber-800">Aplicar a días laborables sustituye los horarios personalizados de estos días por el horario base. También puedes restablecer un día por separado.</p>}
   </div>
   <div className="overflow-hidden rounded-xl border border-brand-100 bg-white">
    {dias.map((d,i)=>{const x=semana[i],errorDia=x.activo?errorHorario(x):null;return <div key={d} className="grid min-w-0 items-center gap-3 border-b border-brand-100 p-3 last:border-b-0 sm:grid-cols-2 xl:grid-cols-[140px_minmax(0,1fr)_minmax(0,1fr)_minmax(100px,0.7fr)_120px]">
      <div><label className="flex items-center gap-2 text-sm font-medium"><input type="checkbox" checked={x.activo} onChange={e=>activarDia(i,e.target.checked)}/>{d}</label>{x.activo&&<p className="mt-1 text-xs text-brand-500">{x.personalizado?'Personalizado':'Horario base'}</p>}</div>
      {x.activo?<><SelectorHora etiqueta="Entrada" accesible={d+' entrada'} valor={x.entrada} onChange={v=>editarDia(i,{entrada:v})}/><SelectorHora etiqueta="Salida" accesible={d+' salida'} valor={x.salida} onChange={v=>editarDia(i,{salida:v})} periodo="PM"/><label className="text-xs text-brand-600">Descanso (min)<input aria-label={d+' descanso'} type="number" min="0" max="719" step="1" className={campo} value={x.pausa} onChange={e=>editarDia(i,{pausa:e.target.value})}/></label><div className="text-sm"><p className={'font-semibold '+(errorDia?'text-rose-700':'text-brand-900')}>{errorDia?'Pendiente':horas(mins[i])}</p>{x.personalizado&&<button type="button" onClick={()=>usarBase(i)} className="mt-1 text-xs font-medium text-brand-700 underline">Usar base</button>}</div>{errorDia&&<p className="text-xs text-rose-700 sm:col-span-2 xl:col-span-5">{errorDia}</p>}</>:<p className="text-sm text-brand-500 sm:col-span-1 xl:col-span-4">Día de descanso</p>}
    </div>})}
   </div>
   <div className="rounded-xl bg-brand-900 p-4 text-white"><p className="text-xs text-brand-200">Jornada semanal efectiva</p><p className="text-2xl font-semibold" aria-live="polite">{incompletos?'Por completar':horas(total)}</p><p className="text-xs text-brand-200">{semana.filter(d=>d.activo).length} días laborables · máximo 48 h semanales{incompletos?' · '+incompletos+' días pendientes':''}</p></div>
   {errorSemana&&<p role="status" className="text-sm text-amber-800">{errorSemana}</p>}
   <label className="block text-xs font-medium">Divisor diario de sueldo autorizado<input type="number" className={campo} min="1" max="31" step="1" required value={divisor} onChange={e=>setDivisor(e.target.value)}/></label>
   {divisor!==''&&!divisorValido&&<p className="text-sm text-rose-700">Introduce un divisor entero entre 1 y 31.</p>}
   <p className="text-xs text-brand-600">Debe corresponder al régimen laboral y al criterio aprobado por RRHH/Gerencia. No se impone un divisor por defecto. El cálculo es una propuesta, no una retención.</p>
  </>:<>
   {registro&&<p className="text-sm text-brand-600">{fecha(registro.fecha)} · {estados[registro.estado]} · {horas(registro.minutos)} programados</p>}
   <label className="block text-xs font-medium">Estado<select className={campo} value={estado} onChange={e=>setEstado(e.target.value as Estado)}>{opciones.filter(x=>x!==registro?.estado).map(x=><option key={x} value={x}>{estados[x]}</option>)}</select></label>
   {tipo==='decidir'&&estado==='INJUSTIFICADA'&&registro&&<p className="text-sm font-semibold text-amber-800">Descuento propuesto: {moneda(registro.sueldo/registro.divisor,registro.moneda)}. Se aplicará únicamente tras validación de la liquidación.</p>}
   <p className="text-xs text-brand-600">Las faltas requieren evaluación. Los feriados, licencias y otros días no exigibles deben registrarse como excluidos cuando corresponda.</p>
  </>}
  <label className="block text-xs font-medium">Motivo / sustento<textarea className={campo} required minLength={10} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label>
  </fieldset>
  {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
  <div className="flex gap-2"><Button type="submit" variant="primary" disabled={busy||!datosValidos||motivo.trim().length<10||motivo.trim().length>500||(tipo==='decidir'&&estado===registro?.estado)}>{busy?'Confirmando…':global?'Aplicar a '+destino.length+' trabajadores con MFA':'Confirmar con MFA'}</Button><Button type="button" onClick={onCancelar} disabled={busy}>Cancelar</Button></div>
 </form>;
}
export function AsistenciaAsesoresPanel(){
 const [datos,setDatos]=useState<Datos|null>(null),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[rev,setRev]=useState(0),[desde,setDesde]=useState(()=>hoy().slice(0,7)+'-01'),[hasta,setHasta]=useState(hoy),[asesor,setAsesor]=useState<number|null>(null),[filtro,setFiltro]=useState('TODOS'),[editor,setEditor]=useState<'jornada'|'global'|'decidir'|null>(null),[registro,setRegistro]=useState<Registro|undefined>(),[busqueda,setBusqueda]=useState('');
 useEffect(()=>{const abort=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(ruta+'?desde='+encodeURIComponent(desde)+'&hasta='+encodeURIComponent(hasta),{cache:'no-store',signal:abort.signal}).then(r=>{if(!abort.signal.aborted)setDatos(r);}).catch(e=>{if(!abort.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar asistencia.');});return()=>abort.abort();},[desde,hasta,rev]);
 const a=datos?.trabajadores.find(x=>x.id===asesor);
 const normalizar=(s:string)=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase();
 const encontrados=(datos?.trabajadores??[]).filter(x=>normalizar(x.nombre+' '+x.codigo+' '+(x.horario??'')).includes(normalizar(busqueda.trim())));
 const registros=(datos?.registros??[]).filter(r=>asesor===null||r.idTrabajador===asesor);
 const visibles=registros.filter(r=>filtro==='TODOS'||r.estado===filtro);
 const descuentos=new Map<string,number>();for(const r of registros)if(r.estado==='INJUSTIFICADA')descuentos.set(r.moneda,(descuentos.get(r.moneda)??0)+r.descuento);
 const cerrar=()=>{setEditor(null);setRegistro(undefined);};
 const guardado=(texto?:string)=>{cerrar();setMensaje(texto??'Registro guardado. No se ha aplicado ningún descuento ni egreso.');setRev(v=>v+1);};
 return <div className="space-y-4">
 {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
 <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold text-brand-900"><Clock className="h-5 w-5"/>Jornadas y asistencia</h2><p className="mt-1 text-sm text-brand-600">Control administrativo de asistencia interna. RRHH configura la jornada y registra o evalúa incidencias.</p></div><Button icon={RefreshCw} disabled={editor!==null} onClick={()=>setRev(v=>v+1)}>Actualizar</Button></div>
 {datos&&<div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-xl border border-brand-100 bg-brand-50/50 p-4"><div><p className="font-semibold text-brand-900">Horario general</p><p className="text-sm text-brand-600">Configura la jornada de varios trabajadores a la vez; personaliza solo las excepciones.</p></div><Button type="button" icon={CalendarDays} variant="primary" disabled={editor!==null||!datos.trabajadores.length} onClick={()=>{setAsesor(null);setEditor('global');}}>Configurar horario general</Button></div>}
 {error?<p role="alert" className="mt-4 text-sm text-rose-700">{error}</p>:datos===null?<p role="status" className="mt-4 text-sm text-brand-500">Consultando asistencia…</p>:<div className="mt-4 space-y-2">
 <label className="block text-xs font-medium text-brand-700">Buscar trabajador<div className="relative mt-1"><Search className="pointer-events-none absolute left-3 top-3 h-4 w-4 text-brand-500"/><input className="w-full rounded-xl border border-brand-200 bg-white py-2.5 pl-10 pr-3 text-sm" placeholder="Nombre, código o modalidad…" value={busqueda} onChange={e=>setBusqueda(e.target.value)} disabled={editor!==null}/></div></label>
 <div className="flex justify-between text-xs text-brand-500"><span>{encontrados.length} de {datos.trabajadores.length} trabajadores</span>{a&&<span>Seleccionado: {a.codigo}</span>}</div>
 <div className="max-h-60 divide-y divide-brand-100 overflow-y-auto rounded-xl border border-brand-100 bg-white">{encontrados.map(x=>{const vigente=x.jornadas.find(j=>j.desde<=hoy()&&j.idCondicion===x.idCondicion);return <button type="button" key={x.id} disabled={editor!==null} aria-pressed={asesor===x.id} onClick={()=>setAsesor(x.id)} className={'flex w-full flex-wrap items-center justify-between gap-2 p-3 text-left transition-colors hover:bg-brand-50 '+(asesor===x.id?'bg-brand-50 ring-1 ring-inset ring-brand-700':'')}><div><p className="font-semibold text-sm text-brand-900">{x.nombre}</p><p className="text-xs text-brand-500">{x.codigo} · {x.horario??'Sin condición'}</p></div><span className={'rounded-full px-2 py-1 text-xs '+(vigente?'bg-emerald-50 text-emerald-800':'bg-amber-50 text-amber-800')}>{vigente?(vigente.origen==='GLOBAL'?'Horario general':'Horario individual'):'Pendiente de configurar'}</span></button>})}{!encontrados.length&&<p className="p-4 text-sm text-brand-500">No se encontraron trabajadores.</p>}</div>
 </div>}
 {a&&<div className="mt-4 border-t border-brand-100 pt-4"><h3 className="font-semibold">{a.nombre}</h3><div className="mt-2 flex flex-wrap gap-2"><Button disabled={editor!==null||a.idCondicion===null} onClick={()=>setEditor('jornada')}>Personalizar horario</Button><Button disabled={editor!==null} onClick={()=>setAsesor(null)}>Todos los trabajadores</Button></div>
 {!a.idCondicion?<div className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900"><p className="font-semibold">Falta una condición económica laboral vigente.</p><p className="mt-1">Registra primero la remuneración y modalidad del trabajador. Después configura su jornada; no podrá marcar asistencia hasta entonces.</p><Link className="mt-2 inline-block font-medium underline" to="/trabajadores">Consultar expediente laboral</Link></div>:!a.jornadas.length&&<p className="mt-3 text-sm text-amber-800">Asigna el horario general o personaliza una jornada para habilitar las marcaciones presenciales.</p>}
 <details className="mt-3"><summary className="cursor-pointer text-sm font-medium">Historial de jornadas</summary>{a.jornadas.map(j=><div key={j.id} className="mt-2 rounded-lg border border-brand-100 p-3"><p className="text-sm font-semibold">Desde {fecha(j.desde)} · {j.origen==='GLOBAL'?'General':'Individual'} · {horas(j.minutos.reduce((n,v)=>n+v,0))} semanales</p><p className="text-xs">{j.minutos.map((v,i)=>dias[i]+': '+(v===0?'Descanso':j.entradas&&j.salidas?mostrarHora(j.entradas[i])+' – '+mostrarHora(j.salidas[i])+' ('+horas(v)+')':horas(v)+' · sin horario histórico')).join(' · ')}</p><p className="text-xs text-brand-500">Divisor {j.divisor} · {j.motivo} · {j.responsable??'Responsable no disponible'}</p>{!!j.revisiones?.length&&<details className="mt-2 text-xs text-brand-600"><summary className="cursor-pointer">Versiones previas de la misma vigencia ({j.revisiones.length})</summary>{j.revisiones.map(r=><div key={r.id} className="mt-2 rounded border border-brand-100 p-2"><p>{r.datos.origen==='GLOBAL'?'General':'Individual'} · {new Date(r.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'})} · {r.responsable??'Sistema'}</p><p>{r.datos.minutos.map((v,i)=>dias[i]+': '+(v===0?'Descanso':r.datos.entradas&&r.datos.salidas?mostrarHora(r.datos.entradas[i])+' – '+mostrarHora(r.datos.salidas[i]):horas(v))).join(' · ')}</p><p>Divisor {r.datos.divisor_dias} · {r.datos.motivo}</p></div>)}</details>}</div>)}{!a.jornadas.length&&<p className="mt-2 text-sm text-brand-500">Sin jornadas registradas.</p>}</details></div>}
 {editor&&<Editor key={editor+'-'+(registro?.id??a?.id)} tipo={editor} asesor={a} asesores={datos?.trabajadores??[]} registro={registro} onCancelar={cerrar} onGuardado={guardado}/>}
 </Card>
 <Card className="p-5"><h2 className="flex items-center gap-2 font-semibold"><CalendarDays className="h-5 w-5"/>Historial de asistencia</h2>
 <div className="mt-3 grid gap-3 sm:grid-cols-3"><label className="text-xs font-medium">Desde<input className={campo} type="date" value={desde} disabled={editor!==null} onChange={e=>{if(e.target.value)setDesde(e.target.value);}}/></label><label className="text-xs font-medium">Hasta<input className={campo} type="date" value={hasta} disabled={editor!==null} onChange={e=>{if(e.target.value)setHasta(e.target.value);}}/></label><label className="text-xs font-medium">Estado<select className={campo} value={filtro} disabled={editor!==null} onChange={e=>setFiltro(e.target.value)}><option value="TODOS">Todos</option>{Object.entries(estados).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label></div>
 <div className="mt-4 grid gap-2 sm:grid-cols-2 xl:grid-cols-4">{[['Presentes','PRESENTE'],['Faltas por evaluar','FALTA_PENDIENTE'],['Justificadas','JUSTIFICADA'],['No justificadas','INJUSTIFICADA']].map(([label,k])=><div key={k} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-600">{label}</p><p className="text-xl font-semibold">{datos?registros.filter(r=>r.estado===k).length:'—'}</p></div>)}</div>
 <p className="mt-3 text-sm font-semibold">Descuentos propuestos: {datos?(descuentos.size?[...descuentos].map(([m,n])=>moneda(n,m)).join(' · '):'Sin descuentos'):'—'}</p>
 {error?<p role="alert" className="mt-4 text-sm text-rose-700">{error}</p>:datos===null?<p className="mt-4 text-sm text-brand-500">Cargando…</p>:visibles.length===0?<p className="mt-4 rounded-lg border border-brand-100 p-6 text-center text-sm text-brand-500">No hay registros en este periodo.</p>:<div className="mt-4 space-y-2">{visibles.map(r=><div key={r.id} className="rounded-lg border border-brand-100 p-3"><div className="flex flex-wrap justify-between gap-2"><div><p className="font-semibold">{r.asesor} · {fecha(r.fecha)}</p><p className="text-xs text-brand-600">{estados[r.estado]} · {horas(r.minutos)} · {r.responsable??'Responsable no disponible'}</p></div><p className="font-semibold">{moneda(r.descuento,r.moneda)}</p></div><p className="mt-1 text-sm">{r.justificacion??r.motivo}</p><details className="mt-2"><summary className="cursor-pointer text-xs">Historial de cambios</summary>{r.historial.map(e=><p key={e.version} className="mt-1 text-xs text-brand-600">{e.evento} · {estados[e.estado]} · {e.motivo} · {e.responsable??'Sistema'} · {new Date(e.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'})}</p>)}</details><Button className="mt-2" size="sm" disabled={editor!==null} onClick={()=>{setRegistro(r);setEditor('decidir');}}>{r.estado==='FALTA_PENDIENTE'?'Evaluar falta':'Rectificar registro'}</Button></div>)}</div>}
 </Card><ControlMarcacionesPanel onCambio={()=>setRev(v=>v+1)}/></div>;
}
