import {useEffect,useState,type FormEvent} from 'react';
import {toast} from 'sonner';
import {CheckCircle2,Clock3,ShieldCheck} from 'lucide-react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {ExpedienteLegalPanel} from './ExpedienteLegalPanel';
import {anulacionesBackend,evidenciasValidas,type EvidenciaLegal,type AccionRegularizacion,type CuentaEgresoAnulacion,type EstadoSolicitud,type MecanismoResolucion,type PropuestaLiquidacionAnulacion,type RegularizacionAnulacion,type TipoOperacion,type CategoriaMotivo} from '../../services/anulacionesBackend';

type Caso={idSolicitud:number;version:number;tipoOperacion:TipoOperacion;requiereRevisionLegal?:boolean;estado:EstadoSolicitud;categoriaMotivo?:CategoriaMotivo;liquidacion?:PropuestaLiquidacionAnulacion|null;regularizacion?:RegularizacionAnulacion|null};
const mecanismos:Array<[MecanismoResolucion,string]>=[['MUTUO_DISENSO','Mutuo disenso'],['RESOLUCION_JUDICIAL','Resolución judicial'],['REQUERIMIENTO_NOTARIAL','Requerimiento notarial acreditado'],['CLAUSULA_RESOLUTORIA','Cláusula resolutoria expresa'],['CANCELACION_COMERCIAL','Cancelación comercial sin contrato vigente'],['CADUCIDAD_SEPARACION','Caducidad de separación']];
const nombres:Record<AccionRegularizacion,string>={LEGAL:'Acreditar revisión jurídica',AUTORIZAR:'Autorizar liquidación',LIQUIDAR:'Verificar liquidación',CERRAR:'Ejecutar cierre definitivo',REABRIR:'Reabrir expediente'};
const moneda=(n:number,m:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:m}).format(n);
export function RegularizacionPanel({caso,gerencia,finanzas,legal,puedeAdjuntar=gerencia,onDone,onBusy}:{caso:Caso;gerencia:boolean;finanzas:boolean;legal:boolean;puedeAdjuntar?:boolean;onDone:()=>void;onBusy:(b:boolean)=>void}){
 const z=caso.regularizacion,l=caso.liquidacion;
 const caducidad=caso.tipoOperacion==='SEPARACION'&&caso.estado==='EJECUTADA'&&caso.categoriaMotivo==='PLAZO_VENCIDO';
 const comercial=caso.tipoOperacion==='SEPARACION'&&!caso.requiereRevisionLegal;
 const acciones:AccionRegularizacion[]=[];
 if(!z?.cerrada){
  if((comercial?gerencia:legal)&&l?.vigente&&!z?.legal&&!z?.autorizada)acciones.push('LEGAL');
  if(gerencia&&z?.legal&&z.vigente&&!z.autorizada)acciones.push('AUTORIZAR');
  if(finanzas&&z?.autorizada&&z.vigente&&!z.liquidada)acciones.push('LIQUIDAR');
  if(gerencia&&z?.liquidada&&z.vigente)acciones.push('CERRAR');
  if(gerencia&&!z?.liquidada)acciones.push('REABRIR');
 }
 const etiquetaAccion=(a:AccionRegularizacion)=>a==='LEGAL'&&comercial?'Acreditar cierre comercial':a==='AUTORIZAR'&&Number(l?.devolucion??0)>0?'Autorizar devolución':a==='REABRIR'&&l?.vigente&&!z?.liquidada?'No autorizar / devolver a revisión':nombres[a];
 const [elegida,setElegida]=useState<AccionRegularizacion|null>(null);
 const accion=elegida&&acciones.includes(elegida)?elegida:acciones[0]??null;
 const [sustento,setSustento]=useState(''),[documentos,setDocumentos]=useState<EvidenciaLegal[]>([]),[mecanismo,setMecanismo]=useState<MecanismoResolucion|''>(caducidad?'CADUCIDAD_SEPARACION':comercial?'CANCELACION_COMERCIAL':'');
 const [liberar,setLiberar]=useState(false),[confirmado,setConfirmado]=useState(false),[cuentas,setCuentas]=useState<CuentaEgresoAnulacion[]>([]),[cuenta,setCuenta]=useState(''),[fecha,setFecha]=useState(''),[referencia,setReferencia]=useState(''),[error,setError]=useState(''),[guardando,setGuardando]=useState(false);
 const requiereEgreso=accion==='LIQUIDAR'&&Number(l?.devolucion??0)>0;
 const respaldos=accion==='LEGAL'?evidenciasValidas(documentos,caso.idSolicitud,['SUSTENTO_CIERRE']):requiereEgreso?evidenciasValidas(documentos,caso.idSolicitud,['COMPROBANTE_DEVOLUCION'],z?.fechaAutorizacion):[];
 const evidencia=respaldos[0]?.idEvidencia??null;
 const pendientes:string[]=[];
 if(documentos.some(d=>d.eliminacionPendiente))pendientes.push('Completa la eliminación pendiente de documentos antes de continuar.');
 if(accion==='LEGAL'&&!mecanismo)pendientes.push('Indica el mecanismo de cierre.');
 if(accion==='LEGAL'&&!evidencia)pendientes.push(documentos.some(d=>d.tipoDocumento==='COMPROBANTE_DEVOLUCION')?'En Documentación del expediente falta un sustento de cierre. El comprobante de devolución no sustituye ese documento.':`En Documentación del expediente, adjunta un ${comercial?'sustento de cierre comercial':'sustento jurídico de cierre'} válido.`);
 if(requiereEgreso&&!evidencia)pendientes.push('Adjunta el comprobante real posterior a la autorización.');
 if(requiereEgreso&&(!cuenta||!fecha||referencia.trim().length<3))pendientes.push('Completa cuenta, fecha y referencia del egreso.');
 if(sustento.trim().length<40)pendientes.push('Escribe un sustento de al menos 40 caracteres.');
 if(!confirmado)pendientes.push('Marca la confirmación de la actuación.');
 const fechaLima=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 useEffect(()=>{if(!requiereEgreso)return;let activo=true;setError('');anulacionesBackend.cuentasEgreso(caso.idSolicitud).then(r=>{if(activo)setCuentas(r.cuentas)}).catch(e=>{if(activo)setError(e instanceof Error?e.message:'No se pudieron consultar las cuentas de egreso.')});return()=>{activo=false}},[requiereEgreso,caso.idSolicitud]);
 const enviar=async(e:FormEvent<HTMLFormElement>)=>{
  e.preventDefault();if(!accion||guardando||!confirmado||sustento.trim().length<40)return;
  if(accion==='LEGAL'&&(!evidencia||!mecanismo)){toast.error('Adjunta un sustento de cierre válido e indica el mecanismo.');return;}
  if(requiereEgreso&&(!evidencia||!cuenta||!fecha||referencia.trim().length<3)){toast.error('Acredite el reembolso real con su comprobante, cuenta, fecha y referencia.');return;}
  setGuardando(true);onBusy(true);
  try{const r=await anulacionesBackend.regularizar(caso.idSolicitud,{versionEsperada:caso.version,accion,sustento:sustento.trim(),idEvidencia:accion==='LEGAL'||requiereEgreso?evidencia:null,idCuenta:requiereEgreso?Number(cuenta):null,fecha:requiereEgreso?fecha:null,referencia:requiereEgreso?referencia.trim():null,mecanismo:accion==='LEGAL'?(mecanismo||null):null,liberarLote:accion==='LEGAL'&&!caducidad&&liberar});
   if(!r.success)throw new Error(r.mensaje||'No se confirmó la regularización.');toast.success(r.mensaje||'Paso registrado.');onDone();
  }catch(e){toast.error(e instanceof Error?e.message:'No fue posible completar el paso.')}finally{setGuardando(false);onBusy(false)}
 };
 return <div className="space-y-3">
  <Card className="p-4">
   <h3 className="flex items-center gap-2 text-sm font-semibold text-brand-900"><ShieldCheck className="h-4 w-4"/>Regularización y cierre</h3>
   <div className="mt-3 grid gap-2 sm:grid-cols-4">
    {([{nombre:comercial?'Acreditación comercial':'Acreditación jurídica',ok:z?.legal},{nombre:'Autorización de Gerencia',ok:z?.autorizada},{nombre:'Liquidación verificada',ok:z?.liquidada},{nombre:'Cierre definitivo',ok:z?.cerrada}]).map((s,i)=><div key={s.nombre} className="rounded-lg border border-brand-100 p-3"><div className="flex items-center gap-2">{s.ok?<CheckCircle2 className="h-4 w-4 text-emerald-600"/>:<Clock3 className="h-4 w-4 text-brand-400"/>}<span className="text-xs font-semibold">{i+1}. {s.nombre}</span></div><p className="mt-1 text-xs text-brand-500">{s.ok?'Registrado':'Pendiente'}</p></div>)}
   </div>
   {caducidad&&<p className="mt-3 text-xs text-brand-600">Esta regularización solo afecta la liquidación; no altera la reserva vencida ni el estado actual del lote.</p>}
   {l?.vigente&&<div className="mt-3 grid gap-3 rounded-lg bg-brand-50 p-3 sm:grid-cols-3"><div><p className="text-xs text-brand-500">Importe recibido</p><p className="font-semibold tabular-nums">{moneda(l.recibido,l.moneda)}</p></div><div><p className="text-xs text-brand-500">Retención propuesta</p><p className="font-semibold tabular-nums">{moneda(l.retencion,l.moneda)}</p></div><div><p className="text-xs text-brand-500">Devolución {z?.autorizada?'autorizada':'solicitada'}</p><p className="font-semibold tabular-nums">{moneda(l.devolucion,l.moneda)}</p></div></div>}
   {!l?.vigente&&!z?.cerrada&&<p className="mt-3 text-sm text-amber-800">Se necesita una propuesta vigente y todos los ingresos conciliados antes de continuar.</p>}
   {z&&!z.vigente&&!z.cerrada&&<p className="mt-3 text-sm text-amber-800">La información cambió. Reabra para revisar si todavía no se verificó un egreso.</p>}
   {z?.codigoEgreso&&<p className="mt-3 text-sm font-medium text-brand-900">Egreso acreditado: {z.codigoEgreso}</p>}
   {!z?.legal&&l?.vigente&&!z?.cerrada&&<p className="mt-3 text-sm text-brand-700">{comercial?'Gerencia: adjunta el sustento de cierre comercial y registra la acreditación. Después podrás autorizar la devolución.':'Gerencia adjunta el sustento de cierre; Asesoría Legal debe revisarlo y acreditar la resolución antes de autorizar.'}</p>}
   {z?.autorizada&&!z.liquidada&&<p className="mt-3 text-sm text-brand-700">{Number(l?.devolucion??0)>0?'Tras realizar el reembolso autorizado, Gerencia adjunta el comprobante y Finanzas verifica el egreso.':'Finanzas verifica la liquidación sin egreso.'}</p>}
   {z?.cerrada&&<p className="mt-3 text-sm font-semibold text-emerald-700">Expediente regularizado y cerrado.</p>}
  </Card>
  <ExpedienteLegalPanel key={caso.idSolicitud+'-regularizacion'} idSolicitud={caso.idSolicitud} puedeCargar={puedeAdjuntar&&!z?.cerrada&&(!z?.autorizada||(!z.liquidada&&Number(l?.devolucion??0)>0))} tiposCarga={z?.autorizada&&!z.liquidada&&Number(l?.devolucion??0)>0?['COMPROBANTE_DEVOLUCION']:['SUSTENTO_CIERRE']} onEvidencias={setDocumentos} bloqueado={guardando} sustentoComercial={comercial} requisitoActual={accion==='LEGAL'?{tipo:'SUSTENTO_CIERRE',idsValidos:respaldos.map(d=>d.idEvidencia),descripcion:comercial?'Adjunta aquí el documento que respalda la cancelación o desistimiento de la separación. Un comprobante de devolución corresponde a una etapa posterior.':'Adjunta aquí el documento que acredita el cierre jurídico.'}:requiereEgreso?{tipo:'COMPROBANTE_DEVOLUCION',idsValidos:respaldos.map(d=>d.idEvidencia),descripcion:'Adjunta aquí el comprobante del egreso real, registrado después de la autorización de Gerencia.'}:undefined}/>
  {accion&&<form onSubmit={e=>void enviar(e)} className="space-y-3 rounded-xl border border-brand-100 p-4">
    <h3 className="text-sm font-semibold text-brand-900">Siguiente acción</h3>
    <Select aria-label="Acción de regularización" value={accion} disabled={guardando} onChange={e=>{setElegida(e.target.value as AccionRegularizacion);setConfirmado(false);setSustento('')}}>{acciones.map(a=><option key={a} value={a}>{etiquetaAccion(a)}</option>)}</Select>
    {accion==='LEGAL'&&<><label className="block text-xs font-medium">{comercial?'Mecanismo de cierre comercial':'Mecanismo jurídico acreditado'}<Select className="mt-1" value={mecanismo} required onChange={e=>setMecanismo(e.target.value as MecanismoResolucion)} disabled={guardando||caducidad||comercial}><option value="">Seleccionar mecanismo</option>{mecanismos.filter(([k])=>caducidad?k==='CADUCIDAD_SEPARACION':comercial?k==='CANCELACION_COMERCIAL':k!=='CADUCIDAD_SEPARACION').map(([k,n])=><option key={k} value={k}>{n}</option>)}</Select></label>
    {!caducidad&&<label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={liberar} onChange={e=>setLiberar(e.target.checked)} disabled={guardando}/>La documentación acredita disponibilidad jurídica del lote para una nueva comercialización.</label>}
    <p className="text-xs text-brand-600">{comercial?'Adjunta el sustento del desistimiento o acuerdo comercial. Verifica las condiciones de separación y que el lote pueda comercializarse nuevamente.':'Adjunta el sustento de cierre arriba. Verifique la eficacia del mecanismo, el acuerdo o notificación, las condiciones de liquidación y la situación registral y posesoria.'} Si no acredita disponibilidad, el lote no se habilita.</p></>}
    {accion==='AUTORIZAR'&&l&&<div className="rounded-lg border border-blue-100 bg-blue-50 p-3 text-sm"><p className="font-semibold text-brand-900">{l.devolucion>0?'Solicitud de devolución por '+moneda(l.devolucion,l.moneda):'Liquidación sin devolución'}</p><p className="mt-1 text-xs text-brand-700">Revisa los fundamentos y la documentación jurídica. Si procede, registra el motivo de aceptación y autoriza este importe exacto. Si no procede o requiere otro importe, selecciona No autorizar / devolver a revisión. Autorizar no registra ni ejecuta una transferencia.</p></div>}
    {requiereEgreso&&l&&<div className="space-y-3"><p className="text-sm font-semibold">Devolución autorizada: {moneda(l.devolucion,l.moneda)}</p><p className="text-xs text-brand-600">La transferencia se realiza fuera de SIGI. Adjunta el archivo que acredita el egreso ya efectuado.</p>
    <label className="block text-xs font-medium">Cuenta de egreso<Select className="mt-1" value={cuenta} required onChange={e=>setCuenta(e.target.value)} disabled={guardando}><option value="">Seleccionar cuenta</option>{cuentas.map(c=><option key={c.idCuenta} value={c.idCuenta}>{c.nombre}{c.terminaEn?' · •••• '+c.terminaEn:''} · {c.moneda}</option>)}</Select></label>
    {error&&<p role="alert" className="text-xs text-rose-700">{error}</p>}
    <div className="grid gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Fecha real de egreso<Input type="date" max={fechaLima} required value={fecha} onChange={e=>setFecha(e.target.value)} disabled={guardando}/></label><label className="text-xs font-medium">Número de operación / referencia<Input maxLength={100} required value={referencia} onChange={e=>setReferencia(e.target.value)} disabled={guardando}/></label></div></div>}
    {accion==='LIQUIDAR'&&!requiereEgreso&&<p className="text-sm text-brand-700">No hay devolución autorizada. Se verificará la liquidación sin generar un ingreso ni un egreso ficticio.</p>}
    {accion==='CERRAR'&&<p className="text-sm text-amber-800">{caducidad?'Se cerrará la regularización de la separación vencida. No se modificará el lote.':'El cierre actualizará la operación y, si aplica, contrato, plan y cuotas pendientes. Los pagos originales se conservarán. El lote solo se habilitará si corresponde.'}</p>}
    {accion==='REABRIR'&&<p className="text-xs text-amber-800">La propuesta no se autorizará en este paso. El expediente regresa a revisión y se invalidan las autorizaciones anteriores no ejecutadas. Indica el motivo y, si corresponde, solicita revisar el importe. No se altera dinero.</p>}
    <label className="block text-xs font-medium">{accion==='AUTORIZAR'?'Motivo de aceptación y autorización':accion==='REABRIR'?'Motivo de no autorización o reapertura':'Sustento verificable'} (40–2000 caracteres)<textarea required minLength={40} maxLength={2000} rows={4} value={sustento} onChange={e=>setSustento(e.target.value)} disabled={guardando} className="mt-1 w-full rounded-md border border-brand-200 p-3 text-sm"/></label>
    <label className="flex items-start gap-2 text-xs"><input type="checkbox" required checked={confirmado} onChange={e=>setConfirmado(e.target.checked)} disabled={guardando}/>{accion==='LIQUIDAR'?'He comprobado la liquidación autorizada y la evidencia del egreso real, cuando corresponda.':accion==='LEGAL'?(comercial?'He comprobado el sustento comercial, las condiciones de separación y los importes.':'He verificado la eficacia jurídica, los documentos y los importes propuestos.'):accion==='AUTORIZAR'?'Autorizo expresamente los importes de la propuesta vigente.':accion==='REABRIR'?'Confirmo que devuelvo el expediente a revisión.':'Confirmo que he revisado el expediente y autorizo este paso.'}</label>
    {(accion==='LEGAL'||requiereEgreso)&&respaldos.length>0&&<p className="rounded-md bg-blue-50 px-3 py-2 text-xs text-brand-700">{respaldos.length} documento(s) válido(s) para esta etapa. Todos permanecen en el expediente; no necesitas seleccionarlos.</p>}
    {pendientes.length>0&&<div className="rounded-md border border-brand-100 bg-brand-50 p-3 text-xs text-brand-700"><p className="font-semibold">Para habilitar esta acción:</p><ul className="mt-1 list-disc space-y-1 pl-4">{pendientes.map(x=><li key={x}>{x}</li>)}</ul></div>}
    <div className="flex justify-end"><Button variant="primary" type="submit" disabled={guardando||pendientes.length>0}>{guardando?'Procesando…':etiquetaAccion(accion)}</Button></div>
  </form>}
 </div>
}
