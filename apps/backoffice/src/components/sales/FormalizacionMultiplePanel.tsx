import {CuentaReceptoraSelect,useCuentasComerciales,cuentasCompatibles} from './CuentaReceptoraSelect';
import { useEffect, useRef, useState } from 'react';
import { toast } from 'sonner';
import { ApiError } from '../../lib/apiClient';
import { Button } from '../ui/Button';
import { Input, Select } from '../ui/Field';
import { Modal } from '../ui/Modal';
import { EditarDatosCompradorModal } from './EditarDatosCompradorModal';
import { crmBackend, type CrmReservaVigenteVenta, type CrmSaleValidationInput, type CrmDatosCompradorVenta, type CrmPreferenciaVentaLote } from '../../services/crmBackend';
import type { LoteResponse } from '../../types/core';
import { coreService } from '../../services/coreService';
import { calcularVenta, validarInicialTotal, tasaEfectivaAnual, formatTea, type CondicionesFrancesas } from '../../utils/financiamientoFrances';
import { formatSoles } from '../../utils/financeMoney';
import { validarPagoVenta, type MetodoPagoVenta } from '../../utils/crmPagoVenta';

type LoteVenta = {idLote:number;codigoLote:string;idProyecto:number;reserva:CrmReservaVigenteVenta|null};
const hoyOperacion=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima'}).format(new Date());
const creditoLote=(l:LoteVenta)=>Number(l.reserva?.montoReservaAplicable??0);
const habilitado=(l:LoteVenta)=>!l.reserva||l.reserva.estado==='VIGENTE';
type Draft = {
 lote:LoteVenta; precio:number; politica:CondicionesFrancesas;
 incluir:boolean; modalidad:'CONTADO'|'FINANCIADA'; inicial:string; cuotas:string;
 metodo:MetodoPagoVenta; fechaOperacion:string; referencia:string; archivo:File|null; idCuentaFinanciera:number|null;
};
type Props = {
 idProspecto:number; reservas:CrmReservaVigenteVenta[]; directos:readonly LoteResponse[];
 onConsultar:(idLote:number,idProyecto:number)=>void; onQuitarDirecto:(idLote:number)=>void; bloqueado:boolean;
 proyectos:Array<{idProyecto:number;nombre:string}>;
 compradorExistente:boolean; puedeReasignar:boolean; asesorNombre:string;
 preferenciasIniciales:readonly CrmPreferenciaVentaLote[]; onPreparacion:(lotes:CrmPreferenciaVentaLote[])=>void;
 observaciones:string; onBusy:(busy:boolean)=>void; onCompleted:()=>void;
};
const credito=(d:Draft)=>creditoLote(d.lote);
const errorInicial=(d:Draft)=>!d.inicial.trim()?'Ingrese la inicial total.':validarInicialTotal(d.inicial,d.precio,credito(d),d.politica);
const errorCuotas=(d:Draft)=>!d.cuotas.trim()||!Number.isInteger(Number(d.cuotas))||Number(d.cuotas)<d.politica.cuotasMin||Number(d.cuotas)>d.politica.cuotasMax?`La cantidad de cuotas debe ser de ${d.politica.cuotasMin} a ${d.politica.cuotasMax} meses.`:null;
const resumen=(d:Draft)=>{
 try {
  if(d.modalidad==='FINANCIADA'&&(errorInicial(d)||errorCuotas(d)))return null;
  return calcularVenta(d.precio,credito(d),d.modalidad==='FINANCIADA'?Number(d.inicial):0,d.modalidad==='FINANCIADA'?Number(d.cuotas):0,d.politica);
 }catch{return null;}
};
const pago=(d:Draft)=>{const r=resumen(d);return r?d.modalidad==='FINANCIADA'?r.inicialAdicional:r.saldoContado:null;};
const mensaje=(e:unknown)=>e instanceof Error?e.message:'No se pudo completar la operación.';

export function FormalizacionMultiplePanel({idProspecto,reservas,directos,proyectos,compradorExistente,puedeReasignar,asesorNombre,observaciones,onBusy,onCompleted,onConsultar,onQuitarDirecto,bloqueado,preferenciasIniciales,onPreparacion}:Props){
 const [drafts,setDrafts]=useState<Draft[]>([]);
 const cuentasComerciales=useCuentasComerciales();
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const [revision,setRevision]=useState(0);
 const [busy,setBusy]=useState(false);
 const [revisar,setRevisar]=useState<Draft[]|null>(null);
 const [confirmar,setConfirmar]=useState<{lotes:Draft[];comprador:CrmDatosCompradorVenta}|null>(null);
 const [incierto,setIncierto]=useState(false);
 const enCurso=useRef(false);
 useEffect(()=>{
  let activo=true;setLoading(true);setError('');setRevisar(null);setConfirmar(null);
  const entradas:LoteVenta[]=[
   ...reservas.map(r=>({idLote:r.idLote,codigoLote:r.codigoLote,idProyecto:r.idProyecto,reserva:r})),
   ...directos.filter(l=>!reservas.some(r=>r.idLote===l.idLote)).map(l=>({idLote:l.idLote,codigoLote:l.codigo,idProyecto:Number(l.idProyecto),reserva:null}))
  ];
  void Promise.all(entradas.map(async lote=>{
   const [p,politica]=await Promise.all([coreService.getCurrentLotPrice(lote.idLote,'PEN'),crmBackend.obtenerCondicionesVenta(idProspecto,lote.idLote)]);
   const precio=Number(p?.precio);
   if(!p||p.idLote!==lote.idLote||!p.activo||p.codigoMoneda!=='PEN'||!Number.isFinite(precio)||precio<=0||!politica?.idPolitica)
    throw new Error('No se verificaron las condiciones del lote '+lote.codigoLote);
   const inicial=politica.modoInicial==='FIJA'?Number(politica.inicialFija):Math.max(Number(politica.inicialMinima??0),creditoLote(lote));
   const guardada=preferenciasIniciales.find(a=>lote.reserva?a.idReserva===lote.reserva.idReserva:a.idReserva==null&&a.idLote===lote.idLote);
   return {lote,precio,politica,incluir:guardada?.incluir??true,modalidad:guardada?.modalidad??(lote.reserva?'FINANCIADA':'CONTADO'),
    inicial:politica.modoInicial==='FIJA'?String(inicial):guardada?.inicial??String(inicial),
    cuotas:guardada?.cuotas??String(Math.max(politica.cuotasMin,Math.min(12,politica.cuotasMax))),
    metodo:guardada?.metodo??'TRANSFERENCIA',fechaOperacion:'',referencia:'',archivo:null,idCuentaFinanciera:null} as Draft;
   })).then(d=>{if(activo)setDrafts(prev=>d.map(n=>{
    const anterior=prev.find(a=>a.lote.idLote===n.lote.idLote);
    if(!anterior||anterior.precio!==n.precio||anterior.politica.idPolitica!==n.politica.idPolitica||credito(anterior)!==credito(n)||anterior.lote.reserva?.estado!==n.lote.reserva?.estado)return n;
    return {...anterior,lote:n.lote,politica:n.politica};
   }));}).catch(e=>{if(activo){setDrafts([]);setError(mensaje(e));}}).finally(()=>{if(activo)setLoading(false);});
  return()=>{activo=false;};
 },[idProspecto,reservas,directos,revision,preferenciasIniciales]);
 useEffect(()=>{if(!loading)onPreparacion(drafts.map(d=>({idLote:d.lote.idLote,idProyecto:d.lote.idProyecto,idReserva:d.lote.reserva?.idReserva??null,incluir:d.incluir,modalidad:d.modalidad,inicial:d.inicial,cuotas:d.cuotas,metodo:d.metodo})));},[drafts,loading,onPreparacion]);
 const actualizar=(id:number,patch:Partial<Draft>)=>setDrafts(prev=>prev.map(d=>d.lote.idLote===id?{...d,...patch}:d));
 const seleccion=drafts.filter(d=>d.incluir);
 const total=seleccion.reduce((s,d)=>s+Math.round((pago(d)??0)*100),0)/100;
 const totalCredito=seleccion.reduce((s,d)=>s+Math.round(credito(d)*100),0)/100;
 const totalInicial=seleccion.reduce((s,d)=>s+Math.round((d.modalidad==='FINANCIADA'?Number(d.inicial)||0:d.precio)*100),0)/100;
 const proyecto=(d:Draft)=>proyectos.find(p=>p.idProyecto===d.lote.idProyecto)?.nombre??'Proyecto '+d.lote.idProyecto;
 const datos=(d:Draft):CrmSaleValidationInput=>({
  idProspecto,idLote:d.lote.idLote,modalidad:d.modalidad,montoTotal:d.precio,
  montoInicial:d.modalidad==='FINANCIADA'?Number(d.inicial):null,
  numeroCuotas:d.modalidad==='FINANCIADA'?Number(d.cuotas):null,tasaInteresMensualPct:null,
  observaciones:observaciones.trim()||null
 });
 const validar=async()=>{
  if(bloqueado||loading||enCurso.current||incierto||!seleccion.length||seleccion.length>20)return;
  enCurso.current=true;setBusy(true);onBusy(true);setError('');
  try {
   const refs=new Set<string>(),huellas=new Set<string>();
   for(const d of seleccion){
    const debe=pago(d);
    if(!habilitado(d.lote))throw new Error(d.lote.codigoLote+': Finanzas debe aprobar la separación.');
    if(debe===null)throw new Error(d.lote.codigoLote+': revise la inicial y número de cuotas.');
    if(debe>0){
     if(!d.fechaOperacion||d.fechaOperacion>hoyOperacion()||d.fechaOperacion<'2000-01-01')throw new Error(d.lote.codigoLote+': Declare la fecha real del comprobante.');
     if(!cuentasCompatibles(cuentasComerciales.cuentas,d.metodo).some(c=>c.idCuenta===d.idCuentaFinanciera))throw new Error(d.lote.codigoLote+': Seleccione una cuenta receptora compatible.');
     const e=validarPagoVenta(d.metodo,d.referencia,d.archivo?[d.archivo]:[]);if(e)throw new Error(d.lote.codigoLote+': '+e);
     const ref=d.referencia.trim().toUpperCase();if(ref&&refs.has(ref))throw new Error('No se puede reutilizar el número de operación de otro lote.');
     if(ref)refs.add(ref);
     if(d.archivo){
      const hash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',await d.archivo.arrayBuffer()))).map(n=>n.toString(16).padStart(2,'0')).join('');
      if(huellas.has(hash))throw new Error('No reutilice el mismo comprobante para otro lote.');huellas.add(hash);
     }
    }
   }
   for(const d of seleccion){
    const v=await crmBackend.validarVenta(datos(d));
    if(!v.elegible||v.idPolitica!==d.politica.idPolitica||Number(v.montoReservaAplicable)!==credito(d)||
     Number(d.modalidad==='FINANCIADA'?v.montoInicialAdicional:v.saldoContado)!==pago(d))
     throw new Error(d.lote.codigoLote+': las condiciones cambiaron. Actualice los lotes antes de continuar.');
   }
   setRevisar(seleccion.map(d=>({...d})));
  }catch(e){setError(mensaje(e));}finally{enCurso.current=false;setBusy(false);onBusy(false);}
 };
 const registrar=async()=>{
  if(!confirmar||enCurso.current||incierto)return;
  enCurso.current=true;setBusy(true);onBusy(true);setError('');
  let enviado=false;
  try{
   const ventas=await Promise.all(confirmar.lotes.map(async d=>{
    const importe=pago(d)!;
    let archivo=d.archivo;
    if(importe>0&&!cuentasCompatibles(cuentasComerciales.cuentas,d.metodo).some(c=>c.idCuenta===d.idCuentaFinanciera))throw new Error(d.lote.codigoLote+': Cuenta receptora no disponible.');
    if(importe>0&&d.metodo==='EFECTIVO'&&!archivo){
     const {crearConstanciaEfectivo}=await import('../../utils/constanciaEfectivo');
     archivo=await crearConstanciaEfectivo({
       concepto:d.modalidad==='FINANCIADA'?'INICIAL':'CONTADO',
       cliente:[confirmar.comprador.nombres,confirmar.comprador.apellidoPaterno,confirmar.comprador.apellidoMaterno].filter(Boolean).join(' '),
       documento:[confirmar.comprador.tipoDocumento,confirmar.comprador.numeroDocumento].filter(Boolean).join(' '),
       proyecto:proyectos.find(p=>p.idProyecto===d.lote.idProyecto)?.nombre??'Proyecto no disponible',
       lotes:[d.lote.codigoLote],centavos:Math.round(importe*100),moneda:'PEN'
      });
    }
    const comprobantes=importe>0&&archivo?[await crmBackend.subirComprobanteVenta(datos(d),archivo)]:[];
    return {...datos(d),creditoEsperado:credito(d),pagoEsperado:importe,
     datosComprador:{...confirmar.comprador,idProyectoInteres:d.lote.idProyecto},
     datosPago:{idPoliticaEsperada:d.politica.idPolitica,metodoPago:importe>0?d.metodo:'EFECTIVO' as const,
      idCuentaFinanciera:importe>0?d.idCuentaFinanciera:null,fechaOperacion:importe>0?d.fechaOperacion:null,numeroOperacion:importe>0?d.referencia.trim()||null:null,comprobantes}};
   }));
   enviado=true;
   const r=await crmBackend.registrarVentasMultiples(ventas);
   if(!r.success||r.ventas.length!==ventas.length)throw new Error('No se recibió confirmación completa.');
   toast.success('Venta registrada',{description:r.ventas.length+' lote(s), cada uno con su contrato y pago pendiente de revisión.'});
   setConfirmar(null);onCompleted();
  }catch(e){
   if(enviado && e instanceof ApiError && [400,403,404,409,422].includes(e.status)){
    // El servidor rechazó la transacción. Permitir corregir y revisar la ficha sin perder el borrador.
    setConfirmar(null);setError(mensaje(e));
   }else if(enviado){setIncierto(true);setConfirmar(null);setError(mensaje(e)+' Consulte el listado de ventas antes de intentar nuevamente.');}
   else setError(mensaje(e));
  }finally{enCurso.current=false;setBusy(false);onBusy(false);}
 };
 if(loading)return <p className="py-4 text-sm text-brand-500">Consultando precios y políticas individuales…</p>;
 if(!drafts.length)return <div className="rounded-xl border border-rose-200 p-3"><p className="text-sm text-rose-700">{error||'No hay lotes para formalizar.'}</p><Button onClick={()=>setRevision(n=>n+1)}>Reintentar</Button></div>;
 return <section className="space-y-4">
  <header className="flex items-start gap-3 border-t border-brand-100 pt-5"><span className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-brand-800 text-xs font-bold text-white">3</span><div><h3 className="text-sm font-semibold text-brand-900">Condiciones y pago por lote</h3><p className="text-xs text-brand-500">Selecciona los lotes a formalizar. Cada lote tiene sus condiciones; solo se descuenta su propia separación confirmada.</p></div></header>
  {drafts.map(d=>{const r=resumen(d),debe=pago(d),id=d.lote.idLote;return <article key={id} className="space-y-3 rounded-xl border border-brand-200 bg-white p-4">
   <div className="flex flex-wrap items-center justify-between gap-2"><label className="flex items-center gap-2 text-sm font-semibold"><input type="checkbox" checked={d.incluir} onChange={e=>actualizar(id,{incluir:e.target.checked})}/>{d.lote.codigoLote}</label><span className="text-xs text-brand-600">{proyecto(d)}</span></div>
   <div className="flex flex-wrap items-center justify-between gap-2">
    <span className={d.lote.reserva?'text-xs font-semibold text-emerald-800':'text-xs font-semibold text-brand-600'}>{d.lote.reserva?'Reserva '+d.lote.reserva.estado.toLowerCase():'Venta directa · Sin separación'}</span>
    <div className="flex flex-wrap gap-2"><Button type="button" size="sm" variant="secondary" disabled={busy} onClick={()=>onConsultar(d.lote.idLote,d.lote.idProyecto)}>Ver ubicación</Button>
     {!d.lote.reserva&&<Button type="button" size="sm" variant="secondary" disabled={busy} onClick={()=>onQuitarDirecto(d.lote.idLote)}>Quitar lote</Button>}</div>
   </div>
   <div className="flex justify-between text-sm"><span>Precio oficial</span><strong>{formatSoles(d.precio)}</strong></div>
   {d.lote.reserva&&<div className="flex justify-between text-sm text-emerald-800"><span>Separación confirmada</span><strong>− {formatSoles(credito(d))}</strong></div>}
   {!habilitado(d.lote)&&<p className="rounded-lg bg-amber-50 p-2 text-xs text-amber-800">Pendiente de aprobación de Finanzas. No puede formalizarse todavía.</p>}
   {d.incluir&&<>
    <label className="block text-xs font-medium">Modalidad<Select value={d.modalidad} onChange={e=>actualizar(id,{modalidad:e.target.value as Draft['modalidad'],archivo:null,referencia:''})}><option value="FINANCIADA">Financiada</option><option value="CONTADO">Al contado</option></Select></label>
    {d.modalidad==='FINANCIADA'&&<div className="grid grid-cols-2 gap-3">
     <label className="min-w-0 text-xs font-medium">Inicial total (S/)
       <Input type="number" step="0.01" min={Math.max(credito(d),Number(d.politica.modoInicial==='FIJA'?d.politica.inicialFija:d.politica.inicialMinima))} max={Math.min(d.precio-0.01,d.politica.modoInicial==='RANGO'&&d.politica.inicialMaxima!=null?d.politica.inicialMaxima:d.precio-0.01)} value={d.inicial} disabled={busy||d.politica.modoInicial==='FIJA'} aria-invalid={!!errorInicial(d)} className={errorInicial(d)?'border-red-500 bg-red-50 focus:border-red-600':''} onChange={e=>actualizar(id,{inicial:e.target.value,archivo:null,referencia:''})}/>
       {errorInicial(d)?<span role="alert" className="mt-1 block text-xs font-semibold text-red-600">{errorInicial(d)}</span>:<span className="mt-1 block text-brand-500">Mínimo: {formatSoles(Math.max(credito(d),Number(d.politica.modoInicial==='FIJA'?d.politica.inicialFija:d.politica.inicialMinima)))}</span>}
     </label>
     <label className="min-w-0 text-xs font-medium">Cuotas ({d.politica.cuotasMin}–{d.politica.cuotasMax})
       <Input type="number" step="1" min={d.politica.cuotasMin} max={d.politica.cuotasMax} value={d.cuotas} disabled={busy} aria-invalid={!!errorCuotas(d)} className={errorCuotas(d)?'border-red-500 bg-red-50 focus:border-red-600':''} onChange={e=>actualizar(id,{cuotas:e.target.value})}/>
       {errorCuotas(d)&&<span role="alert" className="mt-1 block text-xs font-semibold text-red-600">{errorCuotas(d)}</span>}
     </label>
     <p className="col-span-2 text-xs text-brand-500">TEA: {formatTea(tasaEfectivaAnual(d.politica))}% · Política v{d.politica.version}</p>
     {r&&<div className="col-span-2 flex flex-wrap justify-between gap-2 rounded-lg bg-brand-50 p-3 text-xs"><span>Capital: <strong>{formatSoles(r.capitalFinanciado)}</strong></span><span>Cuota mensual: <strong>{formatSoles(r.cuotaMensual)}</strong></span><span>Intereses: <strong>{formatSoles(r.interesTotal)}</strong></span></div>}
    </div>}
    <div className="flex justify-between border-t border-brand-100 pt-2 text-sm"><strong>{d.modalidad==='FINANCIADA'?'Inicial adicional a pagar':'Saldo al contado'}</strong><strong>{debe===null?'—':formatSoles(debe)}</strong></div>
    {debe!==null&&debe>0&&<div className="space-y-2 rounded-lg border border-brand-100 p-3">
     <div className="grid grid-cols-1 gap-3 sm:grid-cols-2"><label className="text-xs font-medium">Método de pago<Select value={d.metodo} onChange={e=>actualizar(id,{metodo:e.target.value as MetodoPagoVenta,referencia:'',archivo:null,idCuentaFinanciera:null})}><option value="TRANSFERENCIA">Transferencia</option><option value="DEPOSITO">Depósito</option><option value="YAPE_PLIN">Yape / Plin</option><option value="EFECTIVO">Efectivo</option><option value="OTRO">Otro</option></Select></label><label className="text-xs font-medium">N.º de operación<Input maxLength={80} disabled={d.metodo==='EFECTIVO'} value={d.referencia} onChange={e=>actualizar(id,{referencia:e.target.value})}/></label></div>
     <label className="block text-xs font-medium">Fecha bancaria del comprobante *<Input type="date" min="2000-01-01" max={hoyOperacion()} value={d.fechaOperacion} onChange={e=>actualizar(id,{fechaOperacion:e.target.value})} required disabled={busy}/></label>
     <CuentaReceptoraSelect cuentas={cuentasComerciales.cuentas} metodo={d.metodo} valor={d.idCuentaFinanciera} onChange={v=>actualizar(id,{idCuentaFinanciera:v})} disabled={busy} cargando={cuentasComerciales.cargando} error={cuentasComerciales.error}/>
      <label className="block text-xs font-semibold">Comprobante exclusivo de {d.lote.codigoLote} {d.metodo==='EFECTIVO'?'(opcional)':'*'}<input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" className="mt-2 block w-full text-xs" onChange={e=>{actualizar(id,{archivo:e.target.files?.[0]??null});e.target.value='';}}/></label>
     {d.archivo&&<div className="flex items-center justify-between gap-2 text-xs"><span className="truncate">{d.archivo.name}</span><Button size="sm" variant="secondary" onClick={()=>actualizar(id,{archivo:null})}>Quitar</Button></div>}
     <p className="text-xs text-brand-500">Un archivo por pago, PDF o imagen hasta 5 MB.</p>
     {d.metodo==='EFECTIVO'&&!d.archivo&&<p className="rounded-lg bg-emerald-50 p-2 text-xs text-emerald-800">No es necesario adjuntar un comprobante. Se generará una declaración interna pendiente de verificación de caja por Finanzas.</p>}
    </div>}
    {debe===0&&<p className="text-xs text-emerald-700">La separación cubre el importe exigible. No se necesita un nuevo comprobante.</p>}
   </>}
  </article>;})}
  <div className="space-y-2 rounded-xl border border-brand-200 bg-brand-50 p-4 text-sm">
   <div className="flex justify-between"><span>Lotes a formalizar</span><strong>{seleccion.length}</strong></div>
   <div className="flex justify-between"><span>Precio total de terrenos</span><strong>{formatSoles(seleccion.reduce((s,d)=>s+Math.round(d.precio*100),0)/100)}</strong></div>
   <div className="flex justify-between"><span>Iniciales y saldos pactados</span><strong>{formatSoles(totalInicial)}</strong></div>
   <div className="flex justify-between text-emerald-800"><span>Separaciones acreditadas</span><strong>− {formatSoles(totalCredito)}</strong></div>
   <div className="flex justify-between border-t border-brand-200 pt-2 text-base"><strong>Total a pagar</strong><strong>{seleccion.every(d=>pago(d)!==null)?formatSoles(total):'Por calcular'}</strong></div>
  </div>
  {error&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-700">{error}</p>}
  <Button variant="primary" disabled={bloqueado||busy||incierto||!seleccion.length||seleccion.length>20||seleccion.some(d=>!habilitado(d.lote)||pago(d)===null)} onClick={()=>void validar()}>Revisar y formalizar {seleccion.length} lote(s)</Button>
  <EditarDatosCompradorModal open={revisar!==null} idProspecto={idProspecto} lote={revisar?.map(d=>d.lote.codigoLote).join(', ')??''} proyecto={revisar?.[0]?proyecto(revisar[0]):''} idProyectoVenta={revisar?.[0]?.lote.idProyecto??0} compradorExistente={compradorExistente} modalidad={revisar?.some(d=>d.modalidad==='FINANCIADA')?'FINANCIADA':'CONTADO'} puedeReasignar={puedeReasignar} asesorNombre={asesorNombre} onClose={()=>setRevisar(null)} onGuardar={comprador=>{if(revisar){setConfirmar({lotes:revisar,comprador});setRevisar(null);}}}/>
  <Modal open={confirmar!==null} onClose={()=>{if(!busy)setConfirmar(null);}} title="Confirmar formalización" description="Se crearán las ventas pendientes juntas, con un contrato por lote. Los pagos en efectivo sin archivo tendrán una declaración interna pendiente de revisión." footer={<div className="flex justify-end gap-2"><Button variant="secondary" disabled={busy} onClick={()=>setConfirmar(null)}>Volver</Button><Button variant="primary" disabled={busy||incierto} onClick={()=>void registrar()}>{busy?'Registrando…':'Confirmar registro'}</Button></div>}>
   {confirmar?.lotes.map(d=><div key={d.lote.idLote} className="flex justify-between border-b border-brand-100 py-3 text-sm"><span>{d.lote.codigoLote} · {d.modalidad==='FINANCIADA'?'Inicial adicional':'Contado'}</span><strong>{formatSoles(pago(d)??0)}</strong></div>)}
   <div className="mt-3 flex justify-between font-semibold"><span>Total a pagar</span><strong>{formatSoles((confirmar?.lotes??[]).reduce((s,d)=>s+Math.round((pago(d)??0)*100),0)/100)}</strong></div>
   {error&&<p role="alert" className="mt-2 text-sm text-rose-700">{error}</p>}
  </Modal>
 </section>;
}
