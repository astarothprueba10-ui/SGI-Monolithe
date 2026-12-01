import {useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {VouchersCuotasPanel} from './VouchersCuotasPanel';
import {ConciliacionIntegralPanel} from './ConciliacionIntegralPanel';
export function CuotasFinanzasPanel(){
 const [vista,setVista]=useState<'cobros'|'incidencias'>('cobros');
 return <div className="space-y-4">
  <Card><CardHeader title="Control financiero de cuotas" description="Revisa comprobantes y confirma ingresos. El destino de cada cuota ya está registrado."/>
   <div className="flex gap-2 p-4"><Button size="sm" variant={vista==='cobros'?'primary':'secondary'} onClick={()=>setVista('cobros')}>Cobros de cuotas</Button>
   <Button size="sm" variant={vista==='incidencias'?'primary':'secondary'} onClick={()=>setVista('incidencias')}>Incidencias</Button></div>
  </Card>
  {vista==='cobros'?<VouchersCuotasPanel destino="CUOTA"/>:<ConciliacionIntegralPanel ambito="CUOTA"/>}
 </div>;
}
