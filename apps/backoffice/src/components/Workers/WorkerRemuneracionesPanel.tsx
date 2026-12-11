import {useEffect,useMemo,useRef,useState,type FormEvent} from 'react';
import {Wallet,RefreshCw,Search} from 'lucide-react';
import {toast} from 'sonner';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';
import {useAuth} from '../../contexts/AuthContext';
import {CondicionesEconomicasPanel,HistorialEconomicoComercial,type DatosEconomicosComerciales} from '../advisors/CondicionesEconomicasPanel';
import {WorkerCompensationFields} from './WorkerCompensationFields';
import {condicionInicial,prepararCondicion,type ModalidadRemuneracion} from './workerCompensationPolicy';
import {nextDay,minimumContractStart} from './contractPolicy';
import {getPeruTodayDateString} from './workerDateUtils';
import type {CatalogosTrabajadorResponse} from '../../types/workers';

type Condicion={id:number;desde:string;modalidad:string;monto:number;moneda:string;idHorario:number|null;motivo:string;responsable:string};
type Trabajador={idTrabajador:number;codigo:string;nombre:string;cargo:string;vinculo:string;tipoAsesor?:'INTERNO'|'EXTERNO'|null;idAsesor?:number|null;comisionExterna?:{desde:string;contado:number;financiada:number}|null;idHorario:number|null;contratoVigente:boolean;otroTrabajador:boolean;historial:Condicion[]};
const endpoint='/crm/asesores-fundamentos/rrhh-remuneraciones';
const etiquetas:Record<string,string>={SUELDO_FIJO:'Sueldo fijo / subvención',SOLO_COMISION:'Solo comisión',HONORARIOS_FIJOS:'Honorarios fijos',GENERAL:'Comisión general histórica',PERSONALIZADA:'Comisión personalizada histórica'};
const integral=(c:Condicion)=>['SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS'].includes(c.modalidad)&&c.moneda==='PEN';
const normalizar=(s:string)=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLowerCase();
const moneda=(m:number,c:string)=>new Intl.NumberFormat('es-PE',{minimumFractionDigits:2,maximumFractionDigits:2}).format(m)+' '+c;

export function WorkerRemuneracionesPanel({catalogos,canEdit,canTransition=false,onSuccess}:{catalogos:CatalogosTrabajadorResponse|null;canEdit:boolean;canTransition?:boolean;onSuccess:()=>void}){
 const [rows,setRows]=useState<Trabajador[]|null>(null),[error,setError]=useState(''),[rev,setRev]=useState(0),[q,setQ]=useState(''),[filtro,setFiltro]=useState('TODOS'),[seleccion,setSeleccion]=useState<number|null>(null);
 const [form,setForm]=useState(condicionInicial),[horario,setHorario]=useState(''),[fecha,setFecha]=useState(''),[motivo,setMotivo]=useState(''),[busy,setBusy]=useState(false),[formError,setFormError]=useState('');
 const [transicion,setTransicion]=useState(false),[vinculoDestino,setVinculoDestino]=useState('');
 const [reclasificar,setReclasificar]=useState(false),[contado,setContado]=useState(''),[financiada,setFinanciada]=useState(''),[confirmado,setConfirmado]=useState(false);
 const {can}=useAuth();
 const [datosComerciales,setDatosComerciales]=useState<DatosEconomicosComerciales|null>(null);
 const [editarTasas,setEditarTasas]=useState(false),[desdeTasas,setDesdeTasas]=useState('');
 const submitting=useRef(false);
 const hoy=getPeruTodayDateString();
 useEffect(()=>{const abort=new AbortController();setRows(null);setDatosComerciales(null);setError('');coreApi.get<Trabajador[]>(endpoint,{cache:'no-store',signal:abort.signal}).then(r=>{if(!abort.signal.aborted)setRows(r)}).catch(e=>{if(!abort.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar')});return()=>abort.abort()},[rev]);
 const trabajador=rows?.find(r=>r.idTrabajador===seleccion),ultima=trabajador?.historial[0];
 const vigente=(r:Trabajador)=>r.historial.find(c=>c.desde<=hoy);
 const configurado=(r:Trabajador)=>r.tipoAsesor==='EXTERNO'?!!r.comisionExterna:!!vigente(r);
 const pendientes=rows?.filter(r=>!configurado(r)).length??0;
 const vinculados=useMemo(()=>(rows??[]).flatMap(r=>r.idAsesor?[r.idAsesor]:[]),[rows]);
 const esExterno=trabajador?.tipoAsesor==='EXTERNO';
 const fichaComercial=datosComerciales?.asesores.find(a=>a.id===trabajador?.idAsesor);
 const versionesExternas=fichaComercial?.comerciales??[];
 const puedeReclasificar=canEdit&&canTransition&&!!trabajador?.idAsesor&&trabajador.tipoAsesor==='INTERNO'&&trabajador.cargo==='ASESOR_INMOBILIARIO'&&trabajador.otroTrabajador&&trabajador.contratoVigente&&!ultima;
 const puedeTransicion=!esExterno&&canEdit&&canTransition&&!!trabajador&&trabajador.otroTrabajador&&trabajador.contratoVigente&&!!ultima&&ultima.moneda==='PEN'&&ultima.desde<hoy;
 const puedeGuardar=!esExterno&&!reclasificar&&(transicion?puedeTransicion:canEdit&&!!trabajador&&trabajador.otroTrabajador&&trabajador.contratoVigente&&(!ultima||integral(ultima)));
 const minFecha=minimumContractStart(hoy,ultima?nextDay(ultima.desde):hoy);
 const vinculoSeleccionado=catalogos?.tiposVinculoLaboral.find(v=>String(v.idTipoVinculoLaboral)===vinculoDestino);
 const vinculo=transicion?vinculoSeleccionado?.codigo:trabajador?.vinculo;
 const esAsesor=trabajador?.cargo==='ASESOR_INMOBILIARIO',servicios=vinculo==='SERVICIOS',practicas=vinculo==='PRACTICAS';
 function seleccionar(r:Trabajador){
  const last=r.historial[0];setEditarTasas(false);setReclasificar(false);setContado('');setFinanciada('');setConfirmado(false);setTransicion(false);setVinculoDestino('');setSeleccion(r.idTrabajador);setForm({...condicionInicial(),modalidad:last&&integral(last)?last.modalidad as ModalidadRemuneracion:''});
  setHorario(r.vinculo==='SERVICIOS'?'':String(last?.idHorario??r.idHorario??''));setFecha(minimumContractStart(hoy,last?nextDay(last.desde):hoy));setMotivo('');setFormError('');
 }
 function iniciarTransicion(){
  if(!trabajador||!puedeTransicion)return;
  setTransicion(true);setVinculoDestino(String(catalogos?.tiposVinculoLaboral.find(v=>v.codigo===trabajador.vinculo)?.idTipoVinculoLaboral??''));
  setFecha(hoy);setMotivo('');setFormError('');setForm({...condicionInicial(),modalidad:ultima&&integral(ultima)?ultima.modalidad as ModalidadRemuneracion:''});
  setHorario(String(trabajador.idHorario??''));
 }
 const tasaValida=(v:string)=>/^\d{1,3}(\.\d{1,4})?$/.test(v)&&Number(v)>=0&&Number(v)<=100;
 async function guardarReclasificacion(e:FormEvent){
  e.preventDefault();if(!trabajador||!puedeReclasificar||!confirmado||!tasaValida(contado)||!tasaValida(financiada)||motivo.trim().length<20||submitting.current)return;
  submitting.current=true;setBusy(true);setFormError('');
  try{await commercialMutation(0,'ASESOR_LABORAL',endpoint+'/reclasificar-externo','POST',{idTrabajador:trabajador.idTrabajador,idAsesor:trabajador.idAsesor,desde:hoy,tasaContado:Number(contado),tasaFinanciada:Number(financiada),contratoConfirmado:true,motivo:motivo.trim()});toast.success('Clasificación de asesor externo regularizada');setSeleccion(null);setRev(r=>r+1);onSuccess()}
  catch(err){setFormError(err instanceof Error?err.message:'No se pudo corregir la clasificación')}
  finally{submitting.current=false;setBusy(false)}
 }
 async function guardarTasas(e:FormEvent){
  e.preventDefault();if(!trabajador?.idAsesor||!trabajador.otroTrabajador||!canTransition||!esExterno||!tasaValida(contado)||!tasaValida(financiada)||motivo.trim().length<20||desdeTasas<hoy||submitting.current)return;
  submitting.current=true;setBusy(true);setFormError('');
  try{await commercialMutation(0,'ASESOR_TASAS','/crm/asesores-fundamentos/'+trabajador.idAsesor+'/externo','POST',{idAsesor:trabajador.idAsesor,desde:desdeTasas,tasaContado:contado,tasaFinanciada:financiada,motivo:motivo.trim()});toast.success('Nueva versión de comisión externa registrada');setSeleccion(null);setRev(v=>v+1);onSuccess()}
  catch(err){setFormError(err instanceof Error?err.message:'No se pudo registrar la comisión externa')}finally{submitting.current=false;setBusy(false)}
 }
 async function guardar(e:FormEvent){
  e.preventDefault();if(!trabajador||!puedeGuardar||submitting.current)return;
  const preparada=prepararCondicion(form,esAsesor,servicios,horario);
  if('error' in preparada){setFormError(preparada.error??'Revise modalidad, importe y jornada.');return;}
  if(!transicion&&ultima&&preparada.payload.modalidad!==ultima.modalidad){setFormError('La transición a otra modalidad requiere revisión especializada. Conserva la modalidad actual.');return;}
  if(!fecha||fecha<minFecha||((transicion||!ultima)&&fecha!==hoy)||motivo.trim().length<(transicion?20:10)||motivo.trim().length>500){setFormError('Revise la fecha de vigencia y el sustento.');return;}
  if(transicion&&(!ultima||!vinculoSeleccionado)){setFormError('Seleccione el nuevo vínculo laboral.');return;}
  if(transicion&&ultima&&preparada.payload.modalidad===ultima.modalidad&&vinculo===trabajador.vinculo&&(servicios?null:Number(horario))===trabajador.idHorario){setFormError('Para modificar solo el importe, utilice la nueva versión económica.');return;}
  submitting.current=true;setBusy(true);setFormError('');
  try{
   await commercialMutation(0,'ASESOR_LABORAL',endpoint+(transicion?'/transicion':''),'POST',{idTrabajador:trabajador.idTrabajador,idCondicionEsperada:ultima?.id??null,desde:fecha,idHorario:servicios?null:Number(horario),motivo:motivo.trim(),condicionEconomica:preparada.payload,...(transicion?{idTipoVinculoLaboral:Number(vinculoDestino)}:{})});
   toast.success(transicion?'Transición laboral registrada':ultima?'Nueva versión registrada':'Condición económica registrada');
   setSeleccion(null);setRev(r=>r+1);onSuccess();
  }catch(err){setFormError(err instanceof Error?err.message:'No se pudo registrar la condición');}
  finally{submitting.current=false;setBusy(false)}
 }
 const filtrados=(rows??[]).filter(r=>normalizar(r.nombre+' '+r.codigo+' '+r.cargo).includes(normalizar(q.trim()))&&(filtro==='TODOS'||(filtro==='PENDIENTES'?!configurado(r):configurado(r))));
 return <div className="space-y-4">
  <Card className="space-y-3 p-4">
   <div className="flex flex-wrap items-start justify-between gap-3"><div className="flex gap-3"><span className="rounded-xl bg-brand-100 p-3 text-brand-800"><Wallet className="h-6 w-6"/></span><div><h2 className="font-semibold text-brand-900">Condiciones económicas del personal</h2><p className="text-sm text-brand-600">Gestiona sueldo, honorarios, comisiones y sus vigencias desde un único expediente.</p></div></div><Button icon={RefreshCw} disabled={busy} onClick={()=>{setSeleccion(null);setRev(v=>v+1)}}>Actualizar</Button></div>
   <div className="grid gap-3 sm:grid-cols-3">{[['Personal activo',rows?.length],['Pendientes de regularización',rows?pendientes:undefined],['Con condición vigente',rows?rows.length-pendientes:undefined]].map(([label,n])=><div key={label} className="rounded-lg border border-brand-100 bg-brand-50 p-3"><p className="text-xs text-brand-600">{label}</p><p className="text-2xl font-semibold text-brand-900">{n??'—'}</p></div>)}</div>
   <div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium"><span className="flex items-center gap-2"><Search className="h-4 w-4"/>Buscar trabajador</span><Input value={q} onChange={e=>setQ(e.target.value)} placeholder="Nombre, código o cargo" disabled={busy}/></label><label className="text-xs font-medium">Estado económico<Select aria-label="Estado económico" value={filtro} onChange={e=>setFiltro(e.target.value)} disabled={busy}><option value="TODOS">Todos</option><option value="PENDIENTES">Pendiente de regularizar</option><option value="CONFIGURADOS">Con condición vigente</option></Select></label></div>
   {error&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{error}</p>}
   {!rows&&!error&&<p className="text-sm text-brand-500">Consultando condiciones económicas…</p>}
   {rows&&filtrados.length===0&&<p className="text-sm text-brand-500">No hay trabajadores que coincidan.</p>}
   <div className="space-y-2">{filtrados.map(r=>{const actual=vigente(r),listo=configurado(r);return <div key={r.idTrabajador} className={'flex flex-wrap items-center justify-between gap-3 rounded-lg border p-3 '+(seleccion===r.idTrabajador?'border-brand-600 bg-brand-50':'border-brand-100')}>
    <div><p className="font-medium text-brand-900">{r.nombre}</p><p className="text-xs text-brand-500">{r.codigo} · {r.vinculo}{r.tipoAsesor?' · Asesor '+r.tipoAsesor.toLowerCase():''}</p>{r.tipoAsesor==='EXTERNO'&&r.comisionExterna?<p className="mt-1 text-xs text-brand-600">Contado {r.comisionExterna.contado}% · Financiada {r.comisionExterna.financiada}%</p>:actual&&<p className="mt-1 text-xs text-brand-600">{actual.modalidad==='SOLO_COMISION'?'Sin sueldo fijo':moneda(actual.monto,actual.moneda)+' / mes'} · Desde {actual.desde}</p>}</div><div className="flex flex-wrap items-center gap-2"><span className={'rounded-full px-2 py-1 text-xs '+(listo?'bg-emerald-50 text-emerald-800':'bg-amber-50 text-amber-800')}>{r.tipoAsesor==='EXTERNO'?(listo?'Solo comisión externa':'Tasas externas pendientes'):actual?etiquetas[actual.modalidad]??actual.modalidad:'Pendiente de regularizar'}</span>{!r.contratoVigente&&<span className="text-xs text-rose-700">Sin contrato vigente</span>}<Button size="sm" disabled={busy} onClick={()=>seleccionar(r)}>{listo?'Ver condición':'Regularizar'}</Button></div>
   </div>})}</div>
  </Card>
  {trabajador&&<Card className="space-y-4 p-4"><div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="font-semibold">{trabajador.nombre}</h3><p className="text-xs text-brand-500">Expediente {trabajador.codigo}</p></div><Button disabled={busy} onClick={()=>setSeleccion(null)}>Cerrar</Button></div>
   <div className="space-y-2"><h4 className="text-sm font-semibold">Historial económico</h4>{!trabajador.historial.length&&<p className="text-sm text-brand-600">No existe condición registrada. No se asignará ningún importe automáticamente.</p>}{trabajador.historial.map(c=><article key={c.id} className="rounded-lg border border-brand-100 p-3 text-sm"><div className="flex flex-wrap justify-between gap-2"><strong>{etiquetas[c.modalidad]??c.modalidad}</strong><span>{moneda(c.monto,c.moneda)}</span></div><p className="text-xs text-brand-600">Desde {c.desde}{c.desde>hoy?' · Programada':vigente(trabajador)?.id===c.id?' · Vigente':' · Histórica'} · {c.responsable||'Responsable no disponible'}</p><p className="mt-1 break-words text-xs">{c.motivo}</p></article>)}</div>
   {puedeReclasificar&&!reclasificar&&<Button type="button" disabled={busy} onClick={()=>{setReclasificar(true);setTransicion(false);setMotivo('');setFormError('')}}>Corregir clasificación a asesor externo</Button>}
   {reclasificar&&<form className="space-y-3 rounded-lg border border-brand-100 p-3" onSubmit={guardarReclasificacion}><h4 className="font-semibold">Regularización de asesor externo</h4><p className="text-sm text-brand-700">Interno → Externo · Prestación de servicios · Solo comisión. No aplica sueldo fijo ni jornada. Se conserva la identidad y el contrato registrado. Solo procede si la clasificación original fue un error y no hay historial económico o ventas firmadas.</p><div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Comisión contado (%)<Input inputMode="decimal" value={contado} onChange={e=>setContado(e.target.value)} required disabled={busy}/></label><label className="text-xs font-medium">Comisión financiada (%)<Input inputMode="decimal" value={financiada} onChange={e=>setFinanciada(e.target.value)} required disabled={busy}/></label></div><label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} disabled={busy}/> Confirmo que revisé el acuerdo vigente y corresponde realmente a prestación de servicios independiente desde su inicio, no a un contrato de planilla.</label><label className="block text-xs font-medium">Sustento de la corrección<Input value={motivo} onChange={e=>setMotivo(e.target.value)} minLength={20} maxLength={500} required disabled={busy}/></label>{formError&&<p role="alert" className="text-sm text-rose-700">{formError}</p>}<div className="flex gap-2"><Button type="button" disabled={busy} onClick={()=>seleccionar(trabajador)}>Cancelar</Button><Button type="submit" variant="primary" disabled={busy||!confirmado||!tasaValida(contado)||!tasaValida(financiada)||motivo.trim().length<20}>Confirmar con MFA</Button></div></form>}
   {esExterno&&<div className="rounded-lg bg-brand-50 p-3 text-sm"><strong>Asesor externo · Solo comisión · Sin horario obligatorio</strong><p>{trabajador.comisionExterna?'Contado: '+trabajador.comisionExterna.contado+'% · Financiada: '+trabajador.comisionExterna.financiada+'%':'Tasas externas pendientes de configuración.'}</p>{can('advisors.conditions_view')&&<details className="mt-3"><summary className="cursor-pointer font-medium">Historial de tasas externas</summary><div className="mt-2">{fichaComercial?<HistorialEconomicoComercial items={versionesExternas}/>:<p>Historial comercial no disponible.</p>}</div></details>}{canTransition&&trabajador.otroTrabajador&&trabajador.idAsesor&&fichaComercial?.externoRegistrado&&!editarTasas&&<Button className="mt-3" onClick={()=>{setEditarTasas(true);setContado(String(trabajador.comisionExterna?.contado??''));setFinanciada(String(trabajador.comisionExterna?.financiada??''));setDesdeTasas(minimumContractStart(hoy,versionesExternas[0]?.desde?nextDay(versionesExternas[0].desde):trabajador.comisionExterna?nextDay(trabajador.comisionExterna.desde):hoy));setMotivo('');setFormError('')}}>Nueva versión de comisión externa</Button>}{editarTasas&&<form className="mt-3 space-y-3" onSubmit={guardarTasas}><div className="grid gap-3 sm:grid-cols-3"><label>Vigente desde<Input type="date" value={desdeTasas} min={hoy} onChange={e=>setDesdeTasas(e.target.value)} required disabled={busy}/></label><label>Comisión contado (%)<Input value={contado} onChange={e=>setContado(e.target.value)} required disabled={busy}/></label><label>Comisión financiada (%)<Input value={financiada} onChange={e=>setFinanciada(e.target.value)} required disabled={busy}/></label></div><label>Sustento de la comisión<Input value={motivo} onChange={e=>setMotivo(e.target.value)} required minLength={20} maxLength={500} disabled={busy}/></label>{formError&&<p role="alert">{formError}</p>}<div className="flex gap-2"><Button type="button" disabled={busy} onClick={()=>setEditarTasas(false)}>Cancelar</Button><Button type="submit" variant="primary" disabled={busy||!tasaValida(contado)||!tasaValida(financiada)||motivo.trim().length<20}>Confirmar con MFA</Button></div></form>}</div>}
   {puedeTransicion&&!transicion&&!reclasificar&&<Button type="button" disabled={busy||!catalogos} onClick={iniciarTransicion}>Cambiar vínculo o tipo de jornada</Button>}
   {transicion&&<Button type="button" disabled={busy} onClick={()=>seleccionar(trabajador)}>Volver a la versión económica</Button>}
   {!puedeGuardar&&!reclasificar&&!esExterno&&<p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-800">{!trabajador.otroTrabajador?'No puedes modificar tu propio expediente.':!trabajador.contratoVigente?'Regulariza el contrato antes de registrar remuneraciones.':ultima&&!integral(ultima)?'La condición comercial histórica se conserva. Requiere revisión especializada para cambiar de esquema.':'Tu perfil solo permite consultar.'}</p>}
   {puedeGuardar&&<form onSubmit={guardar} className="space-y-3"><h4 className="font-semibold">{transicion?'Transición laboral desde hoy':ultima?'Programar nueva versión':'Registrar condición inicial'}</h4><p className="text-xs text-brand-600">Sin cambios retroactivos. {transicion?'La ficha, la nueva remuneración y la jornada se actualizan juntas. Si cambia el vínculo, registra previamente un contrato nuevo con inicio hoy. No se modifican ventas firmadas ni periodos cerrados.':ultima?'Conserva la modalidad y tipo de horario existentes.':'La primera condición empieza hoy.'} Los pagos anteriores no se modifican.</p>
    {transicion&&<label className="block text-xs font-medium">Nuevo vínculo laboral<Select aria-label="Nuevo vínculo laboral" value={vinculoDestino} disabled={busy||!catalogos} onChange={e=>{setVinculoDestino(e.target.value);setHorario('');setForm(condicionInicial());}}><option value="">Seleccione vínculo</option>{catalogos?.tiposVinculoLaboral.filter(v=>['PLANILLA','PRACTICAS','SERVICIOS'].includes(v.codigo)).map(v=><option key={v.idTipoVinculoLaboral} value={v.idTipoVinculoLaboral}>{v.nombre}</option>)}</Select></label>}
    <div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Vigente desde<Input type="date" min={minFecha} value={fecha} onChange={e=>setFecha(e.target.value)} disabled={busy||!ultima||transicion} required/></label>{!servicios&&<label className="text-xs font-medium">Tipo de horario<Select aria-label="Tipo de horario" value={horario} onChange={e=>setHorario(e.target.value)} disabled={busy||(!transicion&&!!ultima)||!catalogos} required><option value="">Selecciona horario</option>{catalogos?.horarios.map(h=><option key={h.idHorario} value={h.idHorario}>{h.nombre}</option>)}</Select></label>}</div>
    <WorkerCompensationFields value={form} onChange={setForm} asesor={esAsesor} servicios={servicios} practicas={practicas} busy={busy} version={!!ultima}/>
    <label className="block text-xs font-medium">Sustento de la condición<Input value={motivo} onChange={e=>setMotivo(e.target.value)} minLength={transicion?20:10} maxLength={500} required disabled={busy}/></label>
    {formError&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{formError}</p>}
    <Button type="submit" variant="primary" disabled={busy||(!servicios&&!catalogos)||motivo.trim().length<(transicion?20:10)||(transicion&&!vinculoSeleccionado)}>{busy?'Confirmando…':'Confirmar con MFA'}</Button>
   </form>}
  </Card>}
  {rows&&can('advisors.conditions_view')&&<CondicionesEconomicasPanel excluirAsesores={vinculados} onDatos={setDatosComerciales}/>}
 </div>;
}
