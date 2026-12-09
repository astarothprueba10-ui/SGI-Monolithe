import {useEffect,useState,type FormEvent} from 'react';
import {Monitor,MapPin,ShieldCheck,Search} from 'lucide-react';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';
import {credencialTerminal,crearCredencialTerminal,guardarTerminal,olvidarTerminal} from '../../utils/terminalAsistencia';

export type SedeTerminal={id:number;nombre:string;activa:boolean};
export type Terminal={id:number;idSede:number;nombre:string;activo:boolean;creado:string;revocadoEn:string|null;ultimaEmision:string|null};
type Modo='TODAS'|'FIJA'|'MULTIPLE';
type AsesorSedes={id:number;nombre:string;codigo:string;modo:Modo;sedes:number[];configurado:boolean};
type Datos={terminales:Terminal[];asesores:AsesorSedes[]};
const ruta='/crm/asesores-fundamentos/marcaciones';
export function TerminalesAsistencia({sedes,sede,gerencia,ocupado,terminalId,onTerminal,onEditing}:{sedes:SedeTerminal[];sede:string;gerencia:boolean;ocupado:boolean;terminalId:number|null;onTerminal:(id:number|null)=>void;onEditing:(editing:boolean)=>void}){
 const [datos,setDatos]=useState<Datos|null>(null),[rev,setRev]=useState(0),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[form,setForm]=useState<'alta'|'revocar'|'sedes'|null>(null),[objetivo,setObjetivo]=useState<Terminal|null>(null),[asesor,setAsesor]=useState<AsesorSedes|null>(null),[nombre,setNombre]=useState(''),[motivo,setMotivo]=useState(''),[modo,setModo]=useState<Modo>('TODAS'),[permitidas,setPermitidas]=useState<number[]>([]),[busy,setBusy]=useState(false),[buscar,setBuscar]=useState('');
 useEffect(()=>{const a=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(ruta+'/terminales',{cache:'no-store',signal:a.signal}).then(x=>{if(!a.signal.aborted)setDatos(x);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No se pudieron consultar los terminales.');});return()=>a.abort();},[rev]);
 useEffect(()=>{onEditing(form!==null);return()=>onEditing(false);},[form,onEditing]);
 const activos=(datos?.terminales??[]).filter(t=>t.activo&&String(t.idSede)===sede&&credencialTerminal(t.id));
 useEffect(()=>{if(!datos||ocupado||form)return;if(!activos.some(t=>t.id===terminalId))onTerminal(activos[0]?.id??null);},[datos,sede,terminalId,ocupado,form]);
 const cerrar=()=>{setForm(null);setObjetivo(null);setAsesor(null);setMotivo('');setError('');};
 function abrirAlta(){setNombre('');setMotivo('');setError('');setForm('alta');}
 function abrirAsesor(a:AsesorSedes){setAsesor(a);setModo(a.modo);setPermitidas(a.sedes);setMotivo('');setError('');setForm('sedes');}
 const validas=permitidas.filter(id=>sedes.some(s=>s.id===id&&s.activa));
 const modoValido=modo==='TODAS'||(validas.length===permitidas.length&&(modo==='FIJA'?validas.length===1:validas.length>=2));
 const valido=motivo.trim().length>=10&&motivo.trim().length<=500&&(form==='alta'?!!sede&&nombre.trim().length>=3&&nombre.trim().length<=120:form==='revocar'?!!objetivo:!!asesor&&modoValido);
 async function guardar(e:FormEvent){e.preventDefault();if(!valido||busy||ocupado)return;setBusy(true);setError('');setMensaje('');
  try{
   if(form==='alta'){
    const {credencial,huella}=await crearCredencialTerminal();
    const r=await commercialMutation<{id:number}>(0,'ASESOR_SEDE',ruta+'/terminales/alta','POST',{operacion:'TERMINAL_ALTA',idSede:Number(sede),nombre:nombre.trim(),huella,motivo:motivo.trim()});
    try{guardarTerminal(r.id,credencial);}catch{throw new Error('El terminal fue autorizado, pero el navegador no pudo conservar su credencial. Revócalo y autoriza otro.');}
    onTerminal(r.id);setMensaje('Terminal autorizado en este navegador.');
   }else if(form==='revocar'&&objetivo){
    await commercialMutation(0,'ASESOR_SEDE',ruta+'/terminales/revocar','POST',{operacion:'TERMINAL_REVOCAR',idTerminal:objetivo.id,motivo:motivo.trim()});olvidarTerminal(objetivo.id);if(terminalId===objetivo.id)onTerminal(null);setMensaje('Terminal revocado. Sus QR ya no son válidos.');
   }else if(form==='sedes'&&asesor){
    await commercialMutation(0,'ASESOR_SEDE',ruta+'/sedes-asignar','POST',{operacion:'SEDES_ASIGNAR',idAsesor:asesor.id,modo,sedes:modo==='TODAS'?[]:validas,motivo:motivo.trim()});setMensaje('Sedes autorizadas actualizadas.');
   }
   cerrar();setRev(v=>v+1);
  }catch(e){setError(e instanceof Error?e.message:'No se pudo completar la operación.');setRev(v=>v+1);}finally{setBusy(false);}
 }
 const filtrados=(datos?.asesores??[]).filter(a=>(a.nombre+' '+a.codigo).toLowerCase().includes(buscar.trim().toLowerCase()));
 return <section className="mt-4 space-y-3 rounded-xl border border-brand-100 bg-white p-4">
  <div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="flex items-center gap-2 font-semibold"><Monitor className="h-5 w-5"/>Terminales autorizados</h3><p className="text-xs text-brand-600">Vincula este navegador a una sede. La emisión no solicita GPS; el teléfono del asesor sí debe acreditar su ubicación.</p></div><div className="flex flex-wrap gap-2"><Button disabled={ocupado||busy||!!form} onClick={()=>setRev(v=>v+1)}>Actualizar terminales</Button>{gerencia&&<Button variant="primary" disabled={ocupado||busy||!!form||!sede||!datos} onClick={abrirAlta}>Autorizar este terminal</Button>}</div></div>
  {mensaje&&<p role="status" className="text-sm text-emerald-700">{mensaje}</p>}
  {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
  {datos&&<><label className="block text-xs font-medium">Terminal de este navegador<Select className="mt-1" value={terminalId??''} disabled={ocupado||busy||!!form} onChange={e=>onTerminal(e.target.value?Number(e.target.value):null)}><option value="">Sin terminal autorizado para esta sede</option>{activos.map(t=><option key={t.id} value={t.id}>{t.nombre}</option>)}</Select></label>
  <div className="max-h-56 divide-y divide-brand-100 overflow-y-auto rounded-lg border border-brand-100">{datos.terminales.filter(t=>String(t.idSede)===sede).map(t=><div key={t.id} className="flex flex-wrap items-center justify-between gap-2 p-3"><div><p className="text-sm font-semibold">{t.nombre}</p><p className="text-xs text-brand-600">#{t.id} · {t.activo?(credencialTerminal(t.id)?'Autorizado en este navegador':'Autorizado en otro navegador'):'Revocado'}{t.ultimaEmision?' · Última emisión: '+new Date(t.ultimaEmision).toLocaleString('es-PE',{timeZone:'America/Lima'}):''}</p></div>{gerencia&&t.activo&&<Button variant="danger" size="sm" disabled={ocupado||busy||!!form} onClick={()=>{setObjetivo(t);setMotivo('');setError('');setForm('revocar');}}>Revocar</Button>}</div>)}{!datos.terminales.some(t=>String(t.idSede)===sede)&&<p className="p-3 text-sm text-brand-500">Esta sede aún no tiene terminales.</p>}</div></>}
  {gerencia&&datos&&<details className="rounded-lg border border-brand-100 p-3" open={form==='sedes'?true:undefined}><summary className="cursor-pointer font-semibold text-sm">Sedes autorizadas por asesor</summary><p className="mt-2 text-xs text-brand-600">Sin asignación explícita, el asesor puede marcar en todas las sedes activas. El cambio se aplica desde la confirmación.</p><label className="mt-3 flex items-center gap-2"><Search className="h-4 w-4"/><Input aria-label="Buscar asesor para sedes" value={buscar} onChange={e=>setBuscar(e.target.value)} placeholder="Buscar por nombre o código"/></label><div className="mt-2 max-h-52 divide-y divide-brand-100 overflow-y-auto">{filtrados.map(a=><div key={a.id} className="flex flex-wrap items-center justify-between gap-2 py-2"><div><p className="text-sm font-medium">{a.nombre}</p><p className="text-xs text-brand-500">{a.codigo} · {a.modo==='TODAS'?'Todas las sedes':a.modo==='FIJA'?'Sede fija':'Múltiples sedes'}{!a.configurado?' (por defecto)':''}</p></div><Button size="sm" disabled={ocupado||busy||!!form} onClick={()=>abrirAsesor(a)}>Asignar sedes</Button></div>)}</div></details>}
  {form&&<form onSubmit={guardar} className="space-y-3 rounded-lg border border-brand-200 bg-brand-50 p-3"><h4 className="font-semibold text-sm">{form==='alta'?'Autorizar navegador · '+(sedes.find(s=>String(s.id)===sede)?.nombre??''):form==='revocar'?'Revocar '+objetivo?.nombre:'Asignar sedes · '+asesor?.nombre}</h4><fieldset disabled={busy||ocupado} className="space-y-3">
  {form==='alta'&&<><p className="text-xs text-brand-600">Autoriza únicamente un equipo de confianza situado en esta oficina. La credencial se conserva en este perfil del navegador; si borras sus datos necesitarás una nueva autorización.</p><label className="block text-xs font-medium">Nombre del terminal<Input className="mt-1" required minLength={3} maxLength={120} value={nombre} onChange={e=>setNombre(e.target.value)} placeholder="Recepción"/></label></>}
  {form==='revocar'&&<p className="text-sm text-rose-700">La revocación es definitiva e invalida los QR emitidos por este terminal.</p>}
  {form==='sedes'&&<><label className="block text-xs font-medium">Tipo de asignación<Select className="mt-1" value={modo} onChange={e=>{setModo(e.target.value as Modo);setPermitidas([]);}}><option value="TODAS">Todas las sedes activas</option><option value="FIJA">Sede fija</option><option value="MULTIPLE">Múltiples sedes</option></Select></label>{modo!=='TODAS'&&<div className="space-y-2">{sedes.filter(s=>s.activa||permitidas.includes(s.id)).map(s=><label key={s.id} className="flex items-center gap-2 text-sm"><input type="checkbox" checked={permitidas.includes(s.id)} disabled={!s.activa&&!permitidas.includes(s.id)} onChange={e=>setPermitidas(prev=>e.target.checked?(modo==='FIJA'?[s.id]:[...prev,s.id]):prev.filter(id=>id!==s.id))}/><MapPin className="h-4 w-4"/>{s.nombre}{!s.activa?' (inactiva)':''}</label>)}</div>}{!modoValido&&<p className="text-xs text-amber-800">Selecciona {modo==='FIJA'?'una sede activa':'al menos dos sedes activas'} y retira las inactivas.</p>}</>}
  <label className="block text-xs font-medium">Sustento de autorización<Input className="mt-1" required minLength={10} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label></fieldset><div className="flex flex-wrap gap-2"><Button type="submit" icon={ShieldCheck} variant="primary" disabled={busy||ocupado||!valido}>Confirmar con MFA</Button><Button disabled={busy} onClick={cerrar}>Cancelar</Button></div></form>}
 </section>;
}
