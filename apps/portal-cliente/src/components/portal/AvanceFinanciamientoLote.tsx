import {useEffect,useState} from 'react';
import {Link} from 'react-router-dom';
import {Card,CardHeader} from '../ui/Card';
import {ProgressBar} from '../ui/ProgressBar';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {progresoOperacion} from '../../utils/estadoFinancieroPrepago';
import type {PortalCronogramaOperacion,PortalCronogramaResponse} from '../../types/portal-cronograma';
export function AvanceFinanciamientoLote({idVenta}:{idVenta:number}) {
 const [op,setOp]=useState<PortalCronogramaOperacion|null>(null);
 const [error,setError]=useState(false);
 const [loading,setLoading]=useState(true);
 useEffect(()=>{const c=new AbortController();setOp(null);setLoading(true);setError(false);
 void portalCoreGet<PortalCronogramaResponse>('/portal-cliente/cronograma',c.signal).then(r=>{if(!c.signal.aborted)setOp(r.items.find(o=>o.idVenta===idVenta)??null);})
 .catch(()=>{if(!c.signal.aborted)setError(true);}).finally(()=>{if(!c.signal.aborted)setLoading(false);});
 return()=>c.abort();},[idVenta]);
 if(loading)return <p role="status" className="text-sm text-slateux-600">Consultando avance de capital…</p>;
 if(error)return <p role="alert" className="text-sm text-warn-700">No se pudo consultar el avance financiero.</p>;
 if(!op?.financiamiento||op.modalidad==='CONTADO'||op.estadoVenta==='ANULADA')return null;
 const avance=progresoOperacion(op);
 return <Card as="section"><CardHeader title="Avance de tu financiamiento" description="Solo capital confirmado, sin incluir intereses."/>
 <div className="space-y-3 p-4">{avance==null?<p className="text-sm text-warn-700">Capital pendiente de conciliación; no se puede determinar un porcentaje exacto.</p>:<>
 <p className="text-2xl font-bold text-ink-800">{avance.toFixed(1)}%</p><ProgressBar value={avance} label="Capital amortizado"/></>}
 <Link to={'/portal/cronograma?venta='+idVenta} className="inline-block text-sm font-semibold text-ink-800 underline">Ver mi cronograma</Link></div></Card>;
}
