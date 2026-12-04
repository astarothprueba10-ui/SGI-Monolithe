import {useEffect,useState,type FormEvent} from 'react';
import {toast} from 'sonner';
import {ShieldCheck,CheckCircle2} from 'lucide-react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {ExpedienteLegalPanel} from './ExpedienteLegalPanel';
import {anulacionesBackend,evidenciasValidas,type EvidenciaLegal,type CuentaEgresoAnulacion,type EstadoSolicitud,type MecanismoResolucion,type PropuestaLiquidacionAnulacion,type RegularizacionAnulacion,type TipoOperacion,type CategoriaMotivo} from '../../services/anulacionesBackend';
type Caso={idSolicitud:number;version:number;tipoOperacion:TipoOperacion;requiereRevisionLegal?:boolean;estado:EstadoSolicitud;categoriaMotivo?:CategoriaMotivo;liquidacion?:PropuestaLiquidacionAnulacion|null;regularizacion?:RegularizacionAnulacion|null};
const mecanismos:Array<[MecanismoResolucion,string]>=[['MUTUO_DISENSO','Mutuo disenso'],['RESOLUCION_JUDICIAL','Resolución judicial'],['REQUERIMIENTO_NOTARIAL','Requerimiento notarial acreditado'],['CLAUSULA_RESOLUTORIA','Cláusula resolutoria expresa'],['CANCELACION_COMERCIAL','Cancelación comercial sin contrato vigente'],['CADUCIDAD_SEPARACION','Caducidad de separación']];
const moneda=(n:number,m:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:m}).format(n);
type Decision='APROBAR'|'OBSERVAR'|'RECHAZAR';
export function RegularizacionPanel({caso,gerencia,puedeRechazar=false,simple=false,onDone,onBusy}:{caso:Caso;gerencia:boolean;puedeRechazar?:boolean;simple?:boolean;onDone:()=>void;onBusy:(b:boolean)=>void}){
 const z=caso.regularizacion,l=caso.liquidacion;
 const caducidad=caso.tipoOperacion==='SEPARACION'&&caso.estado==='EJECUTADA'&&caso.categoriaMotivo==='PLAZO_VENCIDO';
 const comercial=caso.tipoOperacion==='SEPARACION'&&!caso.requiereRevisionLegal;
 const sinLiquidacion=simple&&!l;
 const cerrado=Boolean(z?.cerrada)||(caso.estado==='EJECUTADA'&&!caducidad);
 const [decision,setDecision]=useState<Decision>('APROBAR'),[sustento,setSustento]=useState(''),[documentos,setDocumentos]=useState<EvidenciaLegal[]>([]);
 const [mecanismo,setMecanismo]=useState<MecanismoResolucion|''>(z?.mecanismo??(caducidad?'CADUCIDAD_SEPARACION':comercial||sinLiquidacion?'CANCELACION_COMERCIAL':''));
 const [liberar,setLiberar]=useState(z?.liberarLote??false),[confirmado,setConfirmado]=useState(false),[cuentas,setCuentas]=useState<CuentaEgresoAnulacion[]>([]),[voucher,setVoucher]=useState<File|null>(null),[revisionDocumentos,setRevisionDocumentos]=useState(0),[subiendoVoucher,setSubiendoVoucher]=useState(false),[fecha,setFecha]=useState(''),[referencia,setReferencia]=useState(''),[error,setError]=useState(''),[cargandoCuentas,setCargandoCuentas]=useState(false),[guardando,setGuardando]=useState(false);
 const cuenta=cuentas.length===1?cuentas[0]:null;
 const minimoSustento=decision==='APROBAR'?20:40;
 const requiereEgreso=decision==='APROBAR'&&!z?.liquidada&&Number(l?.devolucion??0)>0;
 const requiereCierre=decision==='APROBAR'&&!z?.liquidada;
 const cierre=evidenciasValidas(documentos,caso.idSolicitud,caso.requiereRevisionLegal?['SUSTENTO_CIERRE','ACUERDO_RESOLUCION']:['SUSTENTO_CIERRE']);
 const pagos=evidenciasValidas(documentos,caso.idSolicitud,['COMPROBANTE_DEVOLUCION']);
 const hoy=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const pendientes:string[]=[];
 if(sustento.trim().length<minimoSustento)pendientes.push(`Registra el motivo de la decisión (mínimo ${minimoSustento} caracteres).`);
 if(!confirmado)pendientes.push('Confirma la decisión.');
 if(documentos.some(d=>d.eliminacionPendiente))pendientes.push('Completa las eliminaciones pendientes.');
 if(decision==='APROBAR'){
  if(!sinLiquidacion&&!l?.vigente&&!z?.liquidada)pendientes.push('Se requiere una propuesta financiera vigente.');
  if(requiereCierre&&!mecanismo)pendientes.push('Indica el mecanismo de cierre.');
  if(requiereCierre&&!cierre.length)pendientes.push(caso.requiereRevisionLegal?'Se requiere el sustento o acuerdo revisado por Legal.':'Adjunta un sustento de cierre comercial.');
  if(sinLiquidacion&&!liberar)pendientes.push('Confirma la disponibilidad del lote.');
  if(requiereEgreso&&!pagos.length)pendientes.push('Adjunta y registra el voucher del egreso.');
  if(requiereEgreso&&!cuenta)pendientes.push('Se requiere una única cuenta receptora conciliada y activa.');
  if(requiereEgreso&&(!fecha||fecha>hoy||referencia.trim().length<3))pendientes.push('Completa la fecha y referencia del egreso.');
 }
 useEffect(()=>{if(!requiereEgreso||!gerencia)return;let activo=true;setError('');setCargandoCuentas(true);anulacionesBackend.cuentasEgreso(caso.idSolicitud).then(r=>{if(activo)setCuentas(r.cuentas)}).catch(e=>{if(activo)setError(e instanceof Error?e.message:'No se pudieron consultar las cuentas.')}).finally(()=>{if(activo)setCargandoCuentas(false)});return()=>{activo=false}},[requiereEgreso,gerencia,caso.idSolicitud]);
 const subirVoucher=async()=>{
  if(!voucher||guardando||subiendoVoucher||!gerencia||cerrado||!requiereEgreso)return;
  setSubiendoVoucher(true);onBusy(true);setDocumentos([]);
  try{await anulacionesBackend.subirEvidencia(caso.idSolicitud,'COMPROBANTE_DEVOLUCION',voucher);setVoucher(null);toast.success('Voucher de egreso registrado en el expediente.');}
  catch(err){toast.error(err instanceof Error?err.message:'No se pudo registrar el voucher.');}
  finally{setSubiendoVoucher(false);onBusy(false);setRevisionDocumentos(v=>v+1);}
 };
 const enviar=async(e:FormEvent<HTMLFormElement>)=>{
  e.preventDefault();if(guardando||subiendoVoucher||!gerencia||cerrado||pendientes.length)return;
  setGuardando(true);onBusy(true);
  try{
   const r=decision==='APROBAR'?await anulacionesBackend.finalizar(caso.idSolicitud,{versionEsperada:caso.version,sustento:sustento.trim(),idEvidenciaCierre:cierre[0]?.idEvidencia??null,idEvidenciaPago:requiereEgreso?pagos[0]?.idEvidencia??null:null,idCuenta:requiereEgreso?cuenta?.idCuenta??null:null,fecha:requiereEgreso?fecha:null,referencia:requiereEgreso?referencia.trim():null,mecanismo:mecanismo||null,liberarLote:!caducidad&&liberar,confirmarEgreso:requiereEgreso&&confirmado}):
   caso.estado==='APROBADA'||caducidad?await anulacionesBackend.regularizar(caso.idSolicitud,{versionEsperada:caso.version,accion:'REABRIR',sustento:sustento.trim()}):await anulacionesBackend.decidir(caso.idSolicitud,{versionEsperada:caso.version,accion:decision==='RECHAZAR'?'RECHAZAR':'DERIVAR_FINANZAS',justificacion:sustento.trim()});
   if(!r.success)throw new Error(r.mensaje||'No se confirmó la decisión.');toast.success(r.mensaje||'Decisión registrada.');onDone();
  }catch(err){toast.error(err instanceof Error?err.message:'No fue posible registrar la decisión.')}finally{setGuardando(false);onBusy(false)}
 };
 return <div className="space-y-3">
  <Card className="p-4">
   <h3 className="flex items-center gap-2 text-sm font-semibold text-brand-900"><ShieldCheck className="h-4 w-4"/>Aprobación y cierre</h3>
   {cerrado?<p className="mt-3 flex items-center gap-2 text-sm font-semibold text-emerald-700"><CheckCircle2 className="h-4 w-4"/>Expediente ejecutado y cerrado.</p>:<p className="mt-2 text-xs leading-relaxed text-brand-600">Gerencia revisa la documentación y toma una única decisión. Al aprobar, se registra la liquidación y se ejecuta el cierre de forma conjunta.</p>}
   {caducidad&&<p className="mt-2 text-xs text-brand-600">La separación ya venció; solo se regulariza su liquidación, sin modificar el lote.</p>}
   {l&&<div className="mt-3 grid gap-3 rounded-lg bg-brand-50 p-3 sm:grid-cols-3">{[{t:'Recibido',n:l.recibido},{t:'Retención',n:l.retencion},{t:'Devolución',n:l.devolucion}].map(k=><div key={k.t}><p className="text-xs text-brand-500">{k.t}</p><p className="mt-1 text-lg font-semibold tabular-nums">{moneda(k.n,l.moneda)}</p></div>)}</div>}
   {sinLiquidacion&&<p className="mt-3 text-sm text-brand-700">Operación sin abonos: no se generará un movimiento financiero.</p>}
   {z?.codigoEgreso&&<p className="mt-2 text-xs text-brand-700">Egreso registrado: {z.codigoEgreso}</p>}
   {!cerrado&&!sinLiquidacion&&!l?.vigente&&!z?.liquidada&&<p className="mt-2 text-sm text-amber-800">Falta una propuesta vigente. Finanzas debe revisar los importes antes del cierre.</p>}
  </Card>
  {<ExpedienteLegalPanel idSolicitud={caso.idSolicitud} puedeCargar={gerencia&&!cerrado&&!z?.liquidada} tiposCarga={['SUSTENTO_CIERRE']} onEvidencias={setDocumentos} revisionExterna={revisionDocumentos} bloqueado={guardando||subiendoVoucher} sustentoComercial={comercial}/>}
  {gerencia&&!cerrado&&<form onSubmit={e=>void enviar(e)} className="space-y-3 rounded-xl border border-brand-100 p-4">
   <h3 className="text-sm font-semibold text-brand-900">Decisión definitiva de Gerencia</h3>
   <Select aria-label="Decisión" value={decision} disabled={guardando} onChange={e=>{setDecision(e.target.value as Decision);setConfirmado(false);setSustento('')}}><option value="APROBAR">Aprobar y ejecutar anulación</option>{!z?.liquidada&&<option value="OBSERVAR">Devolver a evaluación</option>}{puedeRechazar&&!z?.liquidada&&!caducidad&&caso.estado!=='APROBADA'&&<option value="RECHAZAR">Rechazar solicitud</option>}</Select>
   {decision==='APROBAR'&&<>
    {requiereCierre&&<label className="block text-xs font-medium">Mecanismo de cierre<Select className="mt-1" value={mecanismo} disabled={guardando||comercial||caducidad||sinLiquidacion} onChange={e=>setMecanismo(e.target.value as MecanismoResolucion)}><option value="">Seleccionar mecanismo</option>{mecanismos.filter(([k])=>caducidad?k==='CADUCIDAD_SEPARACION':(comercial||sinLiquidacion)?k==='CANCELACION_COMERCIAL':k!=='CADUCIDAD_SEPARACION').map(([k,n])=><option key={k} value={k}>{n}</option>)}</Select></label>}
    {!caducidad&&!z?.liquidada&&<label className="flex gap-2 text-sm"><input type="checkbox" checked={liberar} onChange={e=>setLiberar(e.target.checked)} disabled={guardando}/>La documentación acredita que el lote puede volver a comercializarse.</label>}
    {requiereEgreso&&<div className="space-y-3 rounded-lg border border-blue-100 bg-blue-50/60 p-3">
     <h4 className="text-sm font-semibold text-brand-900">Devolución real: {moneda(l!.devolucion,l!.moneda)}</h4>
     <p className="text-xs leading-relaxed text-brand-700">El sistema no transfiere dinero directamente pero sí registra los datos del reembolso efectivamente entregado y adjunta su comprobante en Documentación del expediente, si aún no se ha efectuado la transacción, no ejecutes el cierre.</p>
     <label className="block text-xs font-medium">Cuenta de egreso<Input className="mt-1" value={cargandoCuentas?'Consultando cuenta receptora…':cuenta?cuenta.nombre+(cuenta.terminaEn?' · •••• '+cuenta.terminaEn:'')+' · '+cuenta.moneda:'Cuenta de origen no disponible'} readOnly disabled aria-label="Cuenta receptora original"/></label>
     <p className="text-xs text-brand-600">El egreso se registra en la misma cuenta donde se concilió el abono original.</p>
     {error&&<p role="alert" className="text-xs text-rose-700">{error}</p>}
     {!cargandoCuentas&&!error&&!cuenta&&<p className="rounded-md border border-amber-200 bg-amber-50 p-2 text-xs text-amber-800">No se identificó una única cuenta receptora activa y conciliada. Finanzas debe revisar la operación antes del cierre.</p>}
     <div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Fecha real de egreso<Input type="date" max={hoy} required value={fecha} onChange={e=>setFecha(e.target.value)} disabled={guardando}/></label><label className="text-xs font-medium">Referencia del egreso<Input maxLength={100} required value={referencia} onChange={e=>setReferencia(e.target.value)} disabled={guardando}/></label></div>
     <div className="space-y-2 rounded-md border border-brand-100 bg-white p-3">
      <p className="text-xs font-semibold text-brand-900">Voucher de operación del egreso *</p>
      {pagos.length>0&&<p className="text-xs text-emerald-700">{pagos.length} comprobante(s) registrado(s) en Documentación del expediente.</p>}
      <input type="file" aria-label="Voucher de egreso" accept=".pdf,.jpg,.jpeg,.png,.webp,application/pdf,image/jpeg,image/png,image/webp" disabled={guardando||subiendoVoucher} className="block w-full text-xs" onChange={e=>{setVoucher(e.target.files?.[0]??null);e.currentTarget.value='';}}/>
      {voucher&&<p className="break-all text-xs text-brand-600">{voucher.name}</p>}
      <p className="text-xs text-brand-500">PDF, JPG, PNG o WebP · hasta 10 MB. Se registra una sola vez en el expediente.</p>
      <Button type="button" disabled={!voucher||guardando||subiendoVoucher} onClick={()=>void subirVoucher()}>{subiendoVoucher?'Registrando…':'Subir voucher de egreso'}</Button>
     </div>
    </div>}
   </>}
   <label className="block text-xs font-medium">Motivo de {decision==='APROBAR'?'aprobación y cierre':decision==='OBSERVAR'?'observación':'rechazo'} ({minimoSustento}–2000 caracteres)<textarea required minLength={minimoSustento} maxLength={2000} rows={4} value={sustento} disabled={guardando} onChange={e=>setSustento(e.target.value)} className="mt-1 w-full rounded-md border border-brand-200 p-3 text-sm"/></label>
   <label className="flex gap-2 text-xs"><input type="checkbox" required checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} disabled={guardando}/>{decision==='APROBAR'?(requiereEgreso?'Confirmo el sustento, autorizo los importes y acredito que el reembolso indicado ya se efectuó.':'Confirmo la documentación y autorizo el cierre y la retención, si corresponde.'):'Confirmo la decisión y su sustento.'}</label>
   {pendientes.length>0&&<div className="rounded-md bg-brand-50 p-3 text-xs text-brand-700"><p className="font-semibold">Requisitos pendientes</p><ul className="mt-1 list-disc space-y-1 pl-4">{pendientes.map(x=><li key={x}>{x}</li>)}</ul></div>}
   <div className="flex justify-end"><Button variant="primary" type="submit" disabled={guardando||subiendoVoucher||pendientes.length>0}>{guardando?'Procesando…':decision==='APROBAR'?'Aprobar y ejecutar anulación':decision==='OBSERVAR'?'Devolver a evaluación':'Rechazar solicitud'}</Button></div>
  </form>}
 </div>
}
