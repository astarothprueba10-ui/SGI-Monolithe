import {useEffect,useRef,useState} from 'react';
import {toast} from 'sonner';
import {Modal} from '../ui/Modal';
import {Button} from '../ui/Button';
import {Input,FieldLabel} from '../ui/Field';
import {coreApi} from '../../lib/apiClient';
import {ContractFields,contractEnd,emptyContract} from './ContractFields';
import {contractLabels,nextDay,minimumContractStart,validateContract,type ContractHistory,type ContractInput} from './contractPolicy';
import {formatWorkerDate} from './workerForm';
import {getPeruTodayDateString} from './workerDateUtils';
import {usePeruToday} from '../../hooks/usePeruToday';
import type {TrabajadorResponse} from '../../types/workers';

export function WorkerContractsModal({worker,canEdit,onClose,onSuccess}:{worker:TrabajadorResponse|null;canEdit:boolean;onClose:()=>void;onSuccess:()=>void}){
 const id=worker?.idTrabajador??0;
 const today=usePeruToday(!!worker);
 const submitting=useRef(false);
 const [history,setHistory]=useState<ContractHistory|null>(null),[loading,setLoading]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState(''),[reload,setReload]=useState(0);
 const [form,setForm]=useState(emptyContract),[start,setStart]=useState(''),[confirming,setConfirming]=useState(false);
 const path='/trabajadores/'+id+'/contratos';
 useEffect(()=>{let active=true;setHistory(null);setError('');setForm(emptyContract());setConfirming(false);if(!id)return;
 setLoading(true);coreApi.get<ContractHistory>(path,{cache:'no-store'}).then(h=>{if(active){setHistory(h);const last=h.contratos.find(c=>!c.fechaTerminacion);setStart(minimumContractStart(getPeruTodayDateString(),last?.fechaFin?nextDay(last.fechaFin):h.resumen.fechaIngreso))}}).catch(e=>{if(active)setError(e instanceof Error?e.message:'No se pudo consultar el historial')}).finally(()=>{if(active)setLoading(false)});return()=>{active=false}},[id,path,reload]);
 const latest=history?.contratos.find(c=>!c.fechaTerminacion);
 const earliest=latest?.fechaFin?nextDay(latest.fechaFin):history?.resumen.fechaIngreso??'';
 const min=minimumContractStart(today,earliest);
 const editable=canEdit&&!!history&&history.resumen.estado!=='TERMINADO'&&(!latest||latest.fechaFin!==null);
 const payload:ContractInput|null=form.modalidad?{modalidad:form.modalidad,fechaInicio:start,fechaFin:contractEnd(form,start),motivo:form.motivo.trim()}:null;
 function prepare(){if(!payload){setError('Selecciona una modalidad contractual.');return}const err=validateContract(payload,min,getPeruTodayDateString());if(err){setError(err);return}setError('');setConfirming(true)}
 async function save(){
  if(!payload||busy||submitting.current||!editable)return;
  const err=validateContract(payload,min,getPeruTodayDateString());
  if(err){setError(err);setConfirming(false);return;}
  submitting.current=true;setBusy(true);setError('');
  try{
   await coreApi.post<ContractHistory>(path,{...payload});
   toast.success('Contrato registrado',{description:'La vigencia de acceso se ha actualizado.'});
   onSuccess();onClose();
  }catch(e){const m=e instanceof Error?e.message:'No se pudo registrar el contrato';setError(m);toast.error('No se pudo registrar el contrato',{description:m});setConfirming(false)}
  finally{submitting.current=false;setBusy(false)}
 }
 return <Modal open={!!worker} onClose={()=>{if(!busy)onClose()}} title="Contratos laborales" description={worker?.codigo+' · '+(worker?.informacionPersonal.nombres??'')+' '+(worker?.informacionPersonal.apellidoPaterno??'')} width="max-w-3xl" footer={<><Button onClick={()=>confirming?setConfirming(false):onClose()} disabled={busy}>{confirming?'Cancelar':'Cerrar'}</Button>{editable&&<Button variant="primary" onClick={confirming?()=>void save():prepare} disabled={busy}>{busy?'Registrando…':confirming?'Confirmar registro':latest?'Renovar contrato':'Registrar contrato'}</Button>}</>}>
  {loading&&<p className="text-sm text-brand-500">Consultando vigencia…</p>}{error&&<p role="alert" className="mb-3 rounded border border-rose-200 bg-rose-50 p-3 text-sm text-rose-700">{error}</p>}
  {!loading&&!history&&<Button onClick={()=>setReload(n=>n+1)}>Reintentar</Button>}
  {history&&<div className="space-y-5">
   <div className="grid gap-3 rounded-lg border border-brand-100 bg-brand-50 p-4 sm:grid-cols-2"><div><p className="text-xs text-brand-500">Estado contractual</p><p className="font-semibold">{contractLabels[history.resumen.estado]}</p></div><div><p className="text-xs text-brand-500">Acceso laboral</p><p className={history.resumen.accesoLaboral?'text-sm text-emerald-700':'text-sm text-rose-700'}>{history.resumen.accesoLaboral?'Permitido según estado laboral':'No permitido'}</p></div><div><p className="text-xs text-brand-500">Inicio del periodo</p>{formatWorkerDate(history.resumen.fechaInicio)}</div><div><p className="text-xs text-brand-500">Vencimiento</p>{history.resumen.modalidad==='INDETERMINADO'?'Sin vencimiento':formatWorkerDate(history.resumen.fechaFin)}</div></div>
   {history.resumen.estado==='PENDIENTE_INICIO'&&<p className="rounded-md border border-amber-200 bg-amber-50 p-3 text-sm text-amber-800">El contrato inicia el {formatWorkerDate(history.resumen.fechaInicio)} (hora de Perú). Hasta esa fecha no se permite crear o activar su cuenta ni iniciar sesión.</p>}
   <div><h3 className="mb-2 text-sm font-semibold">Historial contractual</h3>{history.contratos.length===0?<p className="text-sm text-brand-500">No existen contratos registrados. El acceso requiere un contrato vigente.</p>:history.contratos.map(c=><article key={c.idContrato} className="mb-2 rounded-lg border border-brand-100 p-3 text-sm"><div className="font-semibold">{c.modalidad==='DETERMINADO'?'Plazo determinado':'Plazo indeterminado'} · {formatWorkerDate(c.fechaInicio)} — {c.fechaFin?formatWorkerDate(c.fechaFin):'Sin vencimiento'}</div>{c.fechaTerminacion&&<p className="mt-1 text-xs text-rose-700">Terminado por cese: {formatWorkerDate(c.fechaTerminacion)}</p>}<p className="mt-1 whitespace-pre-wrap break-words">{c.motivo}</p><p className="mt-1 text-xs text-brand-500">Registrado {formatWorkerDate(c.fechaRegistro)} · Responsable: {c.nombreUsuarioRegistro?.trim()||'Nombre no disponible'}</p></article>)}</div>
   {editable&&<div className="space-y-3"><h3 className="font-semibold">{latest?'Renovación contractual':'Registro contractual'}</h3><div><FieldLabel>Fecha de inicio del nuevo periodo *</FieldLabel><Input type="date" min={min} max="9999-12-31" value={start} onChange={e=>setStart(e.target.value)} disabled={busy||confirming}/></div><ContractFields value={form} onChange={setForm} start={start} today={today} busy={busy||confirming}/></div>}
   {!canEdit&&<p className="text-xs text-brand-500">Tu perfil solo permite consultar los contratos. Para registrar o renovar, solicita la intervención de RRHH.</p>}
   {canEdit&&!editable&&<p className="text-xs text-brand-500">No se permite añadir otro periodo a un contrato indeterminado ni a un expediente cesado. Conserva los flujos existentes de cese y reincorporación.</p>}
   {confirming&&<div className="rounded-lg border border-amber-200 bg-amber-50 p-4 text-sm"><strong>Confirma la nueva vigencia</strong><p className="mt-1">Se conservará el historial anterior. La cuenta solo podrá recuperar acceso si cumple todas las restricciones de seguridad.</p></div>}
  </div>}
 </Modal>
}
