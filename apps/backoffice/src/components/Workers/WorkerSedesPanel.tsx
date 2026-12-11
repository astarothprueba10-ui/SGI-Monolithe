import {useEffect,useRef,useState,type FormEvent} from 'react';
import {MapPin,RefreshCw,Search} from 'lucide-react';
import {toast} from 'sonner';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';
type Modo='TODAS'|'FIJA'|'MULTIPLE';
type Version={id:number;modo:Modo;sedes:number[];fecha:string;motivo:string;responsable:string|null};
type Trabajador={id:number;nombre:string;codigo:string;editable:boolean;comercial:boolean;propio:boolean;version:number|null;modo:Modo;sedes:number[];historial:Version[]};
type Sede={id:number;nombre:string;activa:boolean};
type Datos={sedes:Sede[];trabajadores:Trabajador[]};
const ruta='/crm/asesores-fundamentos/marcaciones/rrhh-sedes';
const modos:Record<Modo,string>={TODAS:'Todas las sedes activas',FIJA:'Sede fija',MULTIPLE:'Múltiples sedes'};
const norm=(s:string)=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase();
export function WorkerSedesPanel({canEdit}:{canEdit:boolean}){
 const [datos,setDatos]=useState<Datos|null>(null),[rev,setRev]=useState(0),[q,setQ]=useState(''),[filtro,setFiltro]=useState('TODOS'),[seleccion,setSeleccion]=useState<number|null>(null);
 const [modo,setModo]=useState<Modo>('TODAS'),[sedes,setSedes]=useState<number[]>([]),[motivo,setMotivo]=useState(''),[error,setError]=useState(''),[formError,setFormError]=useState(''),[busy,setBusy]=useState(false);
 const enviando=useRef(false);
 useEffect(()=>{const a=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(ruta,{cache:'no-store',signal:a.signal}).then(r=>{if(!a.signal.aborted)setDatos(r)}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar las sedes.')});return()=>a.abort()},[rev]);
 const trabajador=datos?.trabajadores.find(w=>w.id===seleccion);
 const permite=canEdit&&!!trabajador?.editable&&!trabajador.propio;
 const nombres=(ids:number[])=>ids.map(id=>{const s=datos?.sedes.find(x=>x.id===id);return s?s.nombre+(s.activa?'':' (inactiva)'):'Sede #'+id}).join(', ');
 const validas=sedes.every(id=>datos?.sedes.some(s=>s.id===id&&s.activa));
 const valido=permite&&validas&&(modo==='TODAS'?sedes.length===0:modo==='FIJA'?sedes.length===1:sedes.length>=2)&&motivo.trim().length>=10&&motivo.trim().length<=500;
 const filas=(datos?.trabajadores??[]).filter(w=>!w.comercial&&norm(w.nombre+' '+w.codigo).includes(norm(q.trim()))&&(filtro==='TODOS'||(filtro==='SIN_ASIGNACION'?w.version===null:w.modo===filtro)));
 function abrir(w:Trabajador){setSeleccion(w.id);setModo(w.modo);setSedes(w.sedes);setMotivo('');setFormError('')}
 async function guardar(e:FormEvent){
  e.preventDefault();if(!trabajador||!valido||enviando.current)return;enviando.current=true;setBusy(true);setFormError('');
  try{await commercialMutation(0,'ASESOR_SEDE',ruta,'POST',{operacion:'SEDES_ASIGNAR',idTrabajador:trabajador.id,versionEsperada:trabajador.version,modo,sedes,motivo:motivo.trim()});toast.success('Sedes autorizadas actualizadas');setSeleccion(null);setRev(v=>v+1)}
  catch(err){setFormError(err instanceof Error?err.message:'No se pudo registrar la asignación')}
  finally{enviando.current=false;setBusy(false)}
 }
 return <div className="space-y-4">
 <Card className="space-y-4 p-4">
  <div className="flex flex-wrap items-start justify-between gap-3"><div className="flex gap-3"><span className="rounded-xl bg-brand-100 p-3 text-brand-800"><MapPin className="h-6 w-6"/></span><div><h2 className="font-semibold text-brand-900">Sedes autorizadas del personal</h2><p className="text-sm text-brand-600">Define dónde puede marcar cada trabajador sujeto a asistencia. Los asesores conservan su configuración comercial existente.</p></div></div><Button icon={RefreshCw} disabled={busy} onClick={()=>{setSeleccion(null);setRev(v=>v+1)}}>Actualizar</Button></div>
  <div className="grid gap-3 sm:grid-cols-3">{[['Personal sujeto a asistencia',(datos?.trabajadores??[]).filter(w=>!w.comercial&&w.editable).length],['Asignación explícita',(datos?.trabajadores??[]).filter(w=>!w.comercial&&w.version!==null).length],['Sedes activas',(datos?.sedes??[]).filter(s=>s.activa).length]].map(([t,n])=><div key={t} className="rounded-lg border border-brand-100 bg-brand-50 p-3"><p className="text-xs text-brand-600">{t}</p><p className="text-2xl font-semibold">{datos?n:'—'}</p></div>)}</div>
  <div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium"><span className="flex items-center gap-2"><Search className="h-4 w-4"/>Buscar trabajador</span><Input value={q} onChange={e=>setQ(e.target.value)} disabled={busy} placeholder="Nombre o código"/></label><label className="text-xs font-medium">Tipo de asignación<Select aria-label="Filtrar asignación" value={filtro} onChange={e=>setFiltro(e.target.value)} disabled={busy}><option value="TODOS">Todas</option><option value="SIN_ASIGNACION">Sin asignación explícita</option>{Object.entries(modos).map(([k,t])=><option key={k} value={k}>{t}</option>)}</Select></label></div>
  {error&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{error}</p>}
  {!datos&&!error&&<p className="text-sm text-brand-600">Consultando sedes…</p>}
  {datos&&filas.length===0&&<p className="text-sm text-brand-600">No hay trabajadores que coincidan.</p>}
  <div className="space-y-2">{filas.map(w=><div key={w.id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-brand-100 p-3"><div><p className="font-medium">{w.nombre}</p><p className="text-xs text-brand-500">{w.codigo} · {modos[w.modo]}{w.version===null?' (por defecto)':''}</p>{w.sedes.length>0&&<p className="text-xs text-brand-600">{nombres(w.sedes)}</p>}{!w.editable&&<p className="text-xs text-amber-800">Sin condición de asistencia o contrato vigente</p>}</div><Button size="sm" disabled={busy} onClick={()=>abrir(w)}>{canEdit&&w.editable&&!w.propio?'Configurar sedes':'Ver historial'}</Button></div>)}</div>
 </Card>
 {trabajador&&<Card className="space-y-4 p-4"><div className="flex flex-wrap justify-between gap-2"><div><h3 className="font-semibold">{trabajador.nombre}</h3><p className="text-xs text-brand-500">Expediente {trabajador.codigo}</p></div><Button disabled={busy} onClick={()=>setSeleccion(null)}>Cerrar</Button></div>
  <p className="text-xs text-brand-600">Los cambios se aplican al confirmar y no modifican las marcaciones anteriores. Sin asignación explícita se permiten todas las sedes activas.</p>
  {permite&&<form onSubmit={guardar} className="space-y-3"><label className="block text-xs font-medium">Modalidad de sede<Select aria-label="Modalidad de sede" value={modo} disabled={busy} onChange={e=>{setModo(e.target.value as Modo);setSedes([])}}>{Object.entries(modos).map(([k,t])=><option key={k} value={k}>{t}</option>)}</Select></label>
   {modo!=='TODAS'&&<fieldset disabled={busy} className="space-y-2"><legend className="text-sm font-medium">Sedes permitidas</legend>{datos?.sedes.filter(s=>s.activa||sedes.includes(s.id)).map(s=><label key={s.id} className="flex items-center gap-2 rounded-lg border border-brand-100 p-2 text-sm"><input type={modo==='FIJA'?'radio':'checkbox'} name={modo==='FIJA'?'sede-fija':undefined} checked={sedes.includes(s.id)} disabled={!s.activa&&!sedes.includes(s.id)} onChange={e=>setSedes(prev=>modo==='FIJA'?[s.id]:e.target.checked?[...prev,s.id]:prev.filter(id=>id!==s.id))}/>{s.nombre}{!s.activa?' (inactiva)':''}{!s.activa&&sedes.includes(s.id)&&<button type="button" className="underline" onClick={()=>setSedes(prev=>prev.filter(id=>id!==s.id))}>Retirar</button>}</label>)}</fieldset>}
   <label className="block text-xs font-medium">Sustento de la asignación<Input value={motivo} onChange={e=>setMotivo(e.target.value)} minLength={10} maxLength={500} required disabled={busy}/></label>
   {formError&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{formError}</p>}
   <Button type="submit" variant="primary" disabled={busy||!valido}>{busy?'Confirmando…':'Confirmar con MFA'}</Button>
  </form>}
  {!permite&&<p className="text-sm text-amber-800">{trabajador.propio?'No puedes configurar tu propio expediente.':'Consulta únicamente. La asignación requiere Gerencia y una condición de asistencia vigente.'}</p>}
  <h4 className="text-sm font-semibold">Historial de asignaciones</h4>{trabajador.historial.length===0&&<p className="text-sm text-brand-600">Sin cambios registrados.</p>}
  {trabajador.historial.map(h=><article key={h.id} className="rounded-lg border border-brand-100 p-3 text-sm"><strong>{modos[h.modo]}{h.id===trabajador.version?' · Actual':''}</strong>{h.sedes.length>0&&<p>{nombres(h.sedes)}</p>}<p className="text-xs text-brand-600">{new Date(h.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'})} · {h.responsable||'Responsable no disponible'}</p><p className="mt-1 break-words text-xs">{h.motivo}</p></article>)}
 </Card>}
 </div>
}
