import {useEffect,useRef,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {portalFlujoPrepago,type EstadoFlujoPrepago,type CotizacionPrepago} from '../../lib/portalFlujoPrepago';
import {formatCurrency} from '../../utils/format';
import {cuotasComparables,modalidades} from '../../utils/prepago';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ProyeccionPrepago} from '../../types/portal-prepago';
import {ComprobanteAmortizacion} from './ComprobanteAmortizacion';

const abierta=(q:CotizacionPrepago)=>['CONFORME','EN_REVISION','OBSERVADA'].includes(q.estado)||(q.estado==='SIMULADA'&&q.vigenteHoy);
function EstadoCotizacion({q}:{q:CotizacionPrepago}){
 const estado=q.rectificada?'Rectificada':q.aplicada?'Aplicada':q.evidencia?.estado==='RECIBIDA'?'Pendiente de revisión':q.evidencia?.estado==='OBSERVADA'?'Observada':q.evidencia?.estado==='VERIFICADA'?'Verificada, pendiente de aplicación':q.estado==='SIMULADA'?'Propuesta por confirmar':q.estado==='CONFORME'?'Pendiente de comprobante':q.estado;
 return <div className="rounded-xl border border-slateux-200 p-3 text-sm"><p className="font-semibold">{modalidades[q.modalidad]} · {estado}</p><p>{formatCurrency(q.montoCotizado)} · {q.fechaCorte}</p>{q.evidencia?.mensaje&&<p className="mt-2 break-words">{q.evidencia.mensaje}</p>}{q.aplicada&&<p className="mt-1">El cronograma se actualiza con las aplicaciones confirmadas.</p>}</div>;
}
export function FlujoAmortizacionPortal({operacion,r,cantidad}:{operacion:PortalCronogramaOperacion;r:ProyeccionPrepago|null;cantidad:number}){
 const [datos,setDatos]=useState<EstadoFlujoPrepago|null>(null),[revision,setRevision]=useState(0);
 const [error,setError]=useState<string|null>(null),[ocupado,setOcupado]=useState(false),[acepto,setAcepto]=useState(false);
 const solicitud=useRef<{clave:string;id:string}|null>(null),enCurso=useRef(false);
 const recargar=()=>setRevision(v=>v+1);
 useEffect(()=>{const ctrl=new AbortController();const cargar=()=>void portalFlujoPrepago.estado(operacion.idVenta,ctrl.signal).then(x=>{if(!ctrl.signal.aborted){setDatos(x);setError(null);}}).catch(e=>{if(!ctrl.signal.aborted){setDatos(null);setError(e instanceof Error?e.message:'No se pudo consultar.');}});
 cargar();const timer=window.setInterval(()=>{if(document.visibilityState==='visible')cargar();},30000);
 return()=>{ctrl.abort();window.clearInterval(timer);};},[operacion.idVenta,revision]);
 const q=datos?.items.find(abierta);
 useEffect(()=>{setAcepto(false);},[q?.idSolicitud,q?.estado]);
 const vigente=!!r&&!r.soloEstimacion&&!operacion.cuotas.some(c=>c.enRevision)&&!!cuotasComparables(operacion,r);
 async function accion(fn:()=>Promise<unknown>){if(enCurso.current)return;enCurso.current=true;setOcupado(true);setError(null);try{await fn();recargar();}catch(e){setError(e instanceof Error?e.message:'No se confirmó la operación.');}finally{enCurso.current=false;setOcupado(false);}}
 function cotizar(){if(!r||!vigente||!datos?.habilitado||q)return;const clave=JSON.stringify([r.idPlan,r.modalidad,r.fechaCorte,r.montoReferencialDeposito,cantidad]);
 if(solicitud.current?.clave!==clave)solicitud.current={clave,id:crypto.randomUUID()};const id=solicitud.current.id;
 void accion(()=>portalFlujoPrepago.cotizar(id,r,r.modalidad==='LIQUIDACION_TOTAL'?null:cantidad));}
 if(!datos&&!error)return null;
 const evidencia=q?.evidencia;
 const cargaPermitida=q&&['CONFORME','OBSERVADA'].includes(q.estado)&&(!evidencia||['OBSERVADA','PREPARADA','EXPIRADA'].includes(evidencia.estado));
 return <Card as="section"><CardHeader title="Amortizaciones" description="Propuestas, comprobantes y resultados de revisión de esta compra" action={<Button size="sm" variant="secondary" onClick={recargar}>Actualizar</Button>}/>
 <div className="space-y-3 p-4">{error&&<p role="alert" className="text-sm text-danger-700">{error}</p>}
 {datos&&!datos.habilitado&&<p className="text-sm text-slateux-600">La presentación de comprobantes de amortización todavía no está habilitada. No realices depósitos basados en simulaciones.</p>}
 {datos?.habilitado&&!q&&vigente&&<Button loading={ocupado} type="button" onClick={cotizar}>Preparar propuesta para confirmar</Button>}
 {q&&<><EstadoCotizacion q={q}/>{datos?.habilitado&&q.estado==='SIMULADA'&&q.vigenteHoy&&<div className="space-y-2">
 <p className="text-sm">Importe de la propuesta: <strong>{formatCurrency(q.montoCotizado)}</strong>. Válida para la fecha {q.fechaCorte}; compara el cronograma antes de aceptar.</p>
 <p className="text-xs">Capital a amortizar: {formatCurrency(q.simulacion.capitalExtraordinario)} · Capital restante: {formatCurrency(q.simulacion.capitalDespues)} · Cuotas nuevas: {q.simulacion.cantidadCuotas}</p>
 {q.simulacion.cuotas.length>0&&<details className="rounded-lg border border-slateux-200 p-2 text-sm"><summary className="cursor-pointer font-medium">Ver nuevo cronograma propuesto</summary><div className="overflow-x-auto"><table className="mt-2 w-full text-xs"><thead><tr><th>Cuota</th><th>Vencimiento</th><th>Capital</th><th>Interés</th><th>Importe</th></tr></thead><tbody>{q.simulacion.cuotas.map(c=><tr key={c.numero} className="border-t border-slateux-200 text-center"><td>{c.numero}</td><td>{c.vencimiento}</td><td>{formatCurrency(c.capital)}</td><td>{formatCurrency(c.interes)}</td><td>{formatCurrency(c.importe)}</td></tr>)}</tbody></table></div></details>}
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={acepto} onChange={e=>setAcepto(e.target.checked)}/>Confirmo la modalidad, el importe y el cronograma propuesto.</label>
 <div className="flex gap-2"><Button disabled={!acepto} loading={ocupado} onClick={()=>void accion(()=>portalFlujoPrepago.conformar(q))}>Confirmar propuesta</Button><Button variant="secondary" disabled={ocupado} onClick={()=>void accion(async()=>{await portalFlujoPrepago.cancelar(q.idSolicitud);solicitud.current=null;})}>Cancelar propuesta</Button></div></div>}
 {datos?.habilitado&&cargaPermitida&&<ComprobanteAmortizacion key={q.idSolicitud+'-'+(evidencia?.idCarga??'nueva')+'-'+(evidencia?.estado??'')} q={q} metodos={datos.metodos} onCambio={recargar}/>}</>}
 {datos?.items.filter(x=>x.idSolicitud!==q?.idSolicitud).map(x=><EstadoCotizacion key={x.idSolicitud} q={x}/>)}
 </div></Card>;
}
