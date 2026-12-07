import {useCallback,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {Modal} from '../ui/Modal';
import {Alert} from '../ui/Feedback';
import {prepagoBackend} from '../../services/prepagoBackend';
import {useConsultaPrepago} from '../../hooks/useConsultaPrepago';
import {importePrepago,type DiagnosticoPlan} from '../../types/prepago';
function Verificar({plan,onClose,onGuardado}:{plan:DiagnosticoPlan;onClose:()=>void;onGuardado:()=>void}){
 const consultar=useCallback((s:AbortSignal)=>prepagoBackend.regularizacion(plan.id_venta,s),[plan.id_venta]);
 const {datos,cargando,error}=useConsultaPrepago(consultar,0);
 const [archivo,setArchivo]=useState(''),[tipo,setTipo]=useState<'TNA'|'TEA'>('TNA'),[tasa,setTasa]=useState(''),[motivo,setMotivo]=useState(''),[leido,setLeido]=useState(false),[ocupado,setOcupado]=useState(false),[fallo,setFallo]=useState('');
 const valido=Boolean(archivo&&tasa.trim()&&Number.isFinite(Number(tasa))&&Number(tasa)>=0&&Number(tasa)<=100&&motivo.trim().length>=12&&leido);
 async function verificar(){if(!valido||ocupado)return;setOcupado(true);setFallo('');try{const r=await prepagoBackend.verificarHistorico(plan.id_venta,{idArchivo:Number(archivo),tipoTasa:tipo,tasaAnualPct:Number(tasa),motivo:motivo.trim()});if(!r.verificado)throw new Error('No se confirmó la verificación.');onGuardado();}catch(e){setFallo(e instanceof Error?e.message:'No se pudo verificar.');}finally{setOcupado(false)}}
 const estilo='mt-1 block w-full rounded-md border border-brand-200 p-2 text-sm';
 return <Modal open onClose={()=>{if(!ocupado)onClose()}} title={'Verificar condiciones · '+plan.codigo_venta} description="Revisión única del contrato firmado; no cambia cuotas, pagos ni saldos." footer={<Button disabled={ocupado} onClick={onClose}>Cerrar</Button>}>
 <div className="space-y-4">{cargando&&<p>Consultando documentos…</p>}{error&&<Alert tone="danger" title="No se pudo consultar">{error}</Alert>}
 {datos&&<><div className="grid grid-cols-2 gap-3 text-sm"><div>Capital adelantado: <strong>S/ {importePrepago(datos.capitalCuotasAdelantadas)}</strong></div><div>Interés de cuotas adelantadas: <strong>S/ {importePrepago(datos.interesCuotasAdelantadas)}</strong></div></div>
 <p className="text-sm">Abra el PDF firmado en el expediente de la venta y transcriba exclusivamente la tasa pactada. El sistema valida la coincidencia con cada cuota del cronograma original.</p>
 {!datos.documentosFirmados?.length?<Alert tone="info" title="Falta documento firmado">Complete el expediente contractual antes de verificar la tasa.</Alert>:<>
 <label className="block text-sm">Documento firmado<select className={estilo} value={archivo} onChange={e=>{setArchivo(e.target.value);setLeido(false)}}><option value="">Seleccione el PDF revisado</option>{datos.documentosFirmados.map(d=><option key={d.idArchivo} value={d.idArchivo}>{d.nombre}</option>)}</select></label>
 <div className="grid grid-cols-2 gap-3"><label className="text-sm">Tipo de tasa<select className={estilo} value={tipo} onChange={e=>{setTipo(e.target.value as 'TNA'|'TEA');setLeido(false)}}><option value="TNA">Nominal anual</option><option value="TEA">Efectiva anual</option></select></label><label className="text-sm">Tasa pactada (%)<input className={estilo} type="number" min="0" max="100" step="any" value={tasa} onChange={e=>{setTasa(e.target.value);setLeido(false)}}/></label></div>
 <label className="block text-sm">Sustento de verificación<textarea className={estilo} rows={3} maxLength={500} value={motivo} onChange={e=>setMotivo(e.target.value)} placeholder="Cláusula, página y condiciones revisadas"/></label>
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={leido} onChange={e=>setLeido(e.target.checked)}/>Confirmo que verifiqué el contrato firmado y que la tasa indicada corresponde a sus condiciones originales.</label>
 <Button disabled={!valido||ocupado} onClick={()=>void verificar()}>{ocupado?'Verificando…':'Registrar verificación contractual'}</Button></>}
 {fallo&&<Alert tone="danger" title="No se pudo verificar">{fallo}</Alert>}</>}</div></Modal>;
}
export function VerificacionHistoricaPanel(){
 const [revision,setRevision]=useState(0),[plan,setPlan]=useState<DiagnosticoPlan|null>(null);
 const {datos,error,cargando}=useConsultaPrepago(prepagoBackend.diagnostico,revision);
 const pendientes=datos?.items.filter(x=>!x.tiene_snapshot)??[];
 return <Card><CardHeader title="Condiciones históricas pendientes" description="Solo contratos anteriores a las políticas versionadas. Esta revisión no es una autorización de pago."/>
 <div className="space-y-3 p-4">{cargando&&<p>Consultando contratos…</p>}{error&&<Alert tone="danger" title="No se pudo consultar">{error}</Alert>}
 {!cargando&&!error&&!pendientes.length&&<p className="text-sm text-brand-500">No hay condiciones históricas pendientes de verificar.</p>}
 {pendientes.map(p=><div key={p.id_plan_pago} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-brand-100 p-3"><div><strong>{p.codigo_venta}</strong><p className="text-xs text-brand-500">{p.evidencia_firma?'PDF firmado registrado':'Sin evidencia de firma'} · {p.adelantadas} cuotas adelantadas</p></div><Button size="sm" onClick={()=>setPlan(p)}>Verificar contrato</Button></div>)}</div>
 {plan&&<Verificar plan={plan} onClose={()=>setPlan(null)} onGuardado={()=>{setPlan(null);setRevision(x=>x+1)}}/>}</Card>;
}
