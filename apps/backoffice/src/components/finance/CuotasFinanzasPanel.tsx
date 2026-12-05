import {useState} from 'react';
import {VouchersCuotasPanel} from './VouchersCuotasPanel';
import {CuotasVencidasPanel} from './CuotasVencidasPanel';
import {Card} from '../ui/Card';
export function CuotasFinanzasPanel({onCambio}:{onCambio?:()=>void}={}){
 const [vista,setVista]=useState<'cobros'|'vencidas'>('cobros');
 return <div className="space-y-4">
  <Card className="p-3"><div className="flex flex-wrap gap-2" role="group" aria-label="Tareas de cuotas">
   {([{id:'cobros',label:'Cobros de cuotas'},{id:'vencidas',label:'Cuotas vencidas'}] as const).map(v=><button key={v.id} type="button" aria-pressed={vista===v.id} onClick={()=>setVista(v.id)} className={'rounded-md border px-3 py-2 text-xs font-medium '+(vista===v.id?'bg-brand-900 text-white border-brand-900':'border-brand-200 text-brand-700 hover:bg-brand-50')}>{v.label}</button>)}
  </div></Card>
  {vista==='cobros'?<VouchersCuotasPanel destino="CUOTA" onCambio={onCambio}/>:<CuotasVencidasPanel/>}
 </div>;
}
