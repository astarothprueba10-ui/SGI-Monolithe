import {useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {CobrosVentasPendientesPanel} from './CobrosVentasPendientesPanel';
import {ConciliacionIntegralPanel} from './ConciliacionIntegralPanel';
import {VouchersCuotasPanel} from './VouchersCuotasPanel';
export function VentasFinanzasPanel(){
 const [vista,setVista]=useState<'ventas'|'iniciales'|'incidencias'>('ventas');
 return <div className="space-y-4">
  <Card><CardHeader title="Control financiero de ventas" description="Revisión y conciliación de iniciales y contado, incluidos abonos adicionales."/>
   <div className="flex flex-wrap gap-2 p-4" role="group" aria-label="Tareas de ventas">
    {([{id:'ventas',label:'Cobros de ventas (inicial y contado)'},{id:'iniciales',label:'Iniciales adicionales'},{id:'incidencias',label:'Incidencias'}] as const).map(v=><button key={v.id} type="button" aria-pressed={vista===v.id} onClick={()=>setVista(v.id)} className={'rounded-md border px-3 py-2 text-xs font-medium '+(vista===v.id?'bg-brand-900 text-white border-brand-900':'border-brand-200 text-brand-700')}>{v.label}</button>)}
   </div>
  </Card>
  {vista==='ventas'?<CobrosVentasPendientesPanel/>:vista==='iniciales'?<VouchersCuotasPanel destino="INICIAL"/>:<ConciliacionIntegralPanel ambito="VENTA"/>}
 </div>;
}
