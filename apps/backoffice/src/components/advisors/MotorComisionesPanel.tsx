import {useEffect,useState,type FormEvent} from 'react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';
import {ShieldCheck,History,RefreshCw} from 'lucide-react';
type Item={idVentaAsesor:number;idAsesor:number;asesor:string;tipo:string;participacion:number;tasa:number;monto:number;origenRegla:string};
type Evaluacion={elegible?:boolean;motivo:string;requerido?:number;conciliado?:number;fechaReferenciaPolitica?:string;politicaReferencia?:string;items?:Item[];totalComision?:number;asesor?:string};
type Venta={idVenta:number;codigo:string;precio:number;modalidad:string;moneda:string;historica:boolean;estadoEvaluacion?:string|null;conComision:boolean;huella:string;evaluacion:Evaluacion};
type Datos={motor:{habilitado:boolean;corte:string|null};ventas:Venta[];historicasPendientes?:number};
const ruta='/crm/asesores-fundamentos/motor';
const mensajes:Record<string,string>={
 ELEGIBLE:'Cumple los requisitos de generación',VENTA_NO_FORMALIZADA_O_MODALIDAD_NO_APLICABLE:'Venta no formalizada o modalidad no aplicable',CONTRATO_NO_FIRMADO_VIGENTE:'Contrato sin firma vigente',ANULACION_EN_CURSO_O_EJECUTADA:'Anulación activa o ejecutada',RESERVA_NO_CONCILIADA:'Reserva sin conciliación',PLAN_ORIGINAL_O_RESERVA_INCONSISTENTE:'Plan original o reserva inconsistente',IMPORTE_REQUERIDO_NO_CONCILIADO:'Falta conciliar el importe requerido',IMPORTE_CONCILIADO_INCONSISTENTE:'Importe conciliado inconsistente',ATRIBUCION_COMERCIAL_INCOMPLETA:'Atribución o participación comercial incompleta',CONDICION_LABORAL_NO_CONFIGURADA:'Falta condición económica del asesor',POLITICA_SIN_VIGENCIA:'Política sin vigencia aplicable',ASESOR_O_TASA_NO_HABILITADA:'Asesor o tasa no habilitada',COMISION_PREEXISTENTE_REQUIERE_REVISION:'Comisión anterior requiere revisión',ERROR_MOTOR:'Incidencia técnica del motor'
};
const money=(v:number,mon:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:mon,minimumFractionDigits:2}).format(v);
const field='w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
export function MotorComisionesPanel({onCambio}:{onCambio:()=>void}){
 const [datos,setDatos]=useState<Datos|null>(null),[cargando,setCargando]=useState(true),[revision,setRevision]=useState(0),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[seleccion,setSeleccion]=useState<number|null>(null),[configurar,setConfigurar]=useState(false),[motivo,setMotivo]=useState(''),[sinPago,setSinPago]=useState(false),[busy,setBusy]=useState(false);
 useEffect(()=>{const a=new AbortController();setCargando(true);setError('');void coreApi.get<Datos>(ruta,{cache:'no-store',signal:a.signal}).then(x=>{if(!a.signal.aborted)setDatos(x);}).catch(e=>{if(!a.signal.aborted){setDatos(null);setError(e instanceof Error?e.message:'No se pudo consultar el motor.');}}).finally(()=>{if(!a.signal.aborted)setCargando(false);});return()=>a.abort();},[revision]);
 const venta=datos?.ventas.find(x=>x.idVenta===seleccion);
 const cerrar=()=>{setConfigurar(false);setSeleccion(null);setMotivo('');setSinPago(false);setError('');};
 async function guardar(e:FormEvent){
  e.preventDefault();if(busy||!datos)return;setBusy(true);setError('');setMensaje('');
  try{
   if(configurar){
    await commercialMutation(0,'ASESOR_ACTIVAR',ruta+'/configurar','POST',{habilitar:!datos.motor.habilitado,motivo:motivo.trim()});
    setMensaje('Configuración del motor guardada.');
   }else if(venta&&venta.historica&&!venta.conComision&&venta.evaluacion.elegible&&sinPago){
    await commercialMutation(0,'ASESOR_REGULARIZAR',ruta+'/regularizar','POST',{idVenta:venta.idVenta,motivo:motivo.trim(),sinPagoPrevio:sinPago,huella:venta.huella});
    setMensaje('Regularización registrada. No se ha desembolsado dinero.');
   }else throw new Error('La operación no cumple los requisitos.');
   cerrar();setRevision(v=>v+1);onCambio();
  }catch(e){setError(e instanceof Error?e.message:'No se pudo registrar la operación.');}finally{setBusy(false);}
 }
 if(cargando)return <Card className="p-5"><p role="status" className="text-sm text-brand-500">Consultando evaluación comercial…</p></Card>;
 if(!datos)return <Card className="p-5"><p role="alert" className="text-sm text-rose-700">{error}</p><Button className="mt-3" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button></Card>;
 return <div className="space-y-4">
  {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
  <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold text-brand-900"><ShieldCheck className="h-5 w-5"/>Motor de comisiones</h2><p className="mt-1 text-sm text-brand-600">Generación automática por venta válida. No realiza desembolsos.</p></div><span className={'rounded-full px-3 py-1 text-xs font-semibold '+(datos.motor.habilitado?'bg-emerald-50 text-emerald-700':'bg-amber-50 text-amber-800')}>{datos.motor.habilitado?'Habilitado':'Deshabilitado'}</span></div>
  <p className="mt-3 text-sm text-brand-600">{datos.motor.corte?'Último corte de generación automática: '+new Date(datos.motor.corte).toLocaleString('es-PE',{timeZone:'America/Lima'}):'Sin fecha de activación. Las ventas existentes requieren regularización manual.'}</p>
  <Button className="mt-3" disabled={busy||configurar||seleccion!==null} onClick={()=>{cerrar();setConfigurar(true);}}>{datos.motor.habilitado?'Deshabilitar motor':'Activar para ventas nuevas'}</Button>
  {configurar&&<form onSubmit={guardar} className="mt-4 space-y-3 rounded-lg border border-brand-200 p-4"><p className="text-sm font-semibold">{datos.motor.habilitado?'Detener generación automática':'Activar generación automática'}</p><p className="text-xs text-brand-600">Requiere una política vigente y las condiciones económicas reales de todos los asesores internos operativos. No genera comisiones de ventas anteriores al nuevo corte. Utilizar solo después de validar el flujo.</p><label className="block text-xs font-medium">Motivo de la decisión<textarea className={field+' mt-1'} required minLength={10} maxLength={500} value={motivo} disabled={busy} onChange={e=>setMotivo(e.target.value)}/></label><div className="flex gap-2"><Button type="submit" variant="primary" disabled={busy}>{busy?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" onClick={cerrar} disabled={busy}>Cancelar</Button></div></form>}
  </Card>
  {!(datos.motor.habilitado&&datos.historicasPendientes===0)&&<Card className="p-5"><div className="flex flex-wrap justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold text-brand-900"><History className="h-5 w-5"/>Revisión de ventas y regularización histórica</h2><p className="mt-1 text-sm text-brand-600">Bandeja temporal de regularización. {datos.historicasPendientes??'—'} ventas históricas por resolver; hasta 100, priorizando pendientes. No genera comisiones retroactivas automáticamente.</p></div><Button icon={RefreshCw} disabled={busy||configurar||seleccion!==null} onClick={()=>setRevision(v=>v+1)}>Actualizar</Button></div>
   {datos.ventas.length===0?<p className="mt-4 text-sm text-brand-500">No hay ventas contratadas para revisar.</p>:<div className="mt-4 grid gap-3 lg:grid-cols-2">{datos.ventas.map(v=>{const finalizada=v.conComision||v.estadoEvaluacion==='SIN_COMISION'||v.estadoEvaluacion==='GENERADA';return <div key={v.idVenta} className="rounded-lg border border-brand-100 p-4"><div className="flex flex-wrap items-center justify-between gap-2"><p className="font-semibold text-brand-900">{v.codigo}</p><span className="rounded-md bg-brand-50 px-2 py-1 text-xs text-brand-600">{v.historica?'Histórica':'Motor automático'}</span></div><p className="mt-1 text-sm text-brand-700">{v.modalidad} · {money(v.precio,v.moneda)}</p><p className="mt-2 text-xs text-brand-500">{finalizada?v.estadoEvaluacion==='SIN_COMISION'?'Evaluada · sin comisión':'Comisión registrada':mensajes[v.evaluacion.motivo]??v.evaluacion.motivo}</p>{v.evaluacion.asesor&&<p className="mt-1 text-xs text-brand-500">{v.evaluacion.asesor}</p>}{v.evaluacion.requerido!==undefined&&<p className="mt-1 text-xs text-brand-500">Requerido {money(v.evaluacion.requerido,v.moneda)} · Conciliado {money(v.evaluacion.conciliado??0,v.moneda)}</p>}{v.evaluacion.totalComision!==undefined&&<p className="mt-2 font-semibold text-brand-900">{finalizada?'Comisión calculada':'Comisión estimada'}: {money(v.evaluacion.totalComision,v.moneda)}</p>}<Button className="mt-3" size="sm" disabled={busy||configurar||seleccion!==null} onClick={()=>{cerrar();setSeleccion(v.idVenta);}}>Revisar detalle</Button></div>})}</div>}
   {venta&&<div className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/30 p-4"><div className="flex items-center justify-between"><h3 className="font-semibold text-brand-900">{venta.codigo} · Evaluación</h3><Button size="sm" disabled={busy} onClick={cerrar}>Cerrar</Button></div>
    <p className="text-sm text-brand-600">{mensajes[venta.evaluacion.motivo]??venta.evaluacion.motivo}</p>
    {venta.evaluacion.fechaReferenciaPolitica&&<p className="text-xs text-brand-600">Referencia de condiciones: {venta.evaluacion.fechaReferenciaPolitica} · {venta.evaluacion.politicaReferencia==='REGULARIZACION_ACTUAL'?'Reglas vigentes al revisar; no implica derecho histórico automático.':'Fecha de firma.'}</p>}
    {venta.evaluacion.items?.map(i=><div key={i.idVentaAsesor} className="rounded-md border border-brand-100 bg-white p-3"><p className="font-medium">{i.asesor}</p><p className="text-xs text-brand-600">Participación {i.participacion}% · Tasa {i.tasa}% · {i.origenRegla}</p><p className="mt-1 font-semibold">{money(i.monto,venta.moneda)}</p></div>)}
    {venta.historica&&!venta.conComision&&venta.estadoEvaluacion!=='SIN_COMISION'&&venta.estadoEvaluacion!=='GENERADA'&&venta.evaluacion.elegible&&<form onSubmit={guardar} className="space-y-3"><label className="block text-xs font-medium">Sustento de regularización histórica<textarea className={field+' mt-1'} required minLength={20} maxLength={500} disabled={busy} value={motivo} onChange={e=>setMotivo(e.target.value)}/></label><label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={sinPago} onChange={e=>setSinPago(e.target.checked)} disabled={busy}/><span>He verificado que la operación es real, que las condiciones económicas corresponden y que no existe un pago previo fuera del sistema.</span></label><Button type="submit" variant="primary" disabled={busy||!sinPago||motivo.trim().length<20}>{busy?'Confirmando…':'Regularizar con MFA'}</Button></form>}
   </div>}
   {error&&<p role="alert" className="mt-3 rounded-md bg-rose-50 p-3 text-sm text-rose-700">{error}</p>}
  </Card>}
 </div>;
}
