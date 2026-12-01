import {useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {ConciliacionIntegralPanel} from './ConciliacionIntegralPanel';
import {AplicacionesPagosPanel} from './AplicacionesPagosPanel';
import {VouchersCuotasPanel} from './VouchersCuotasPanel';
export function IncidenciasFinanzasPanel(){
 const [abierto,setAbierto]=useState(false);
 const [vista,setVista]=useState<'alertas'|'recuperacion'|'historicos'>('alertas');
 return <Card className="mt-4"><CardHeader title="Incidencias y correcciones financieras" description="Uso excepcional: seguimiento, recuperación de cobros anteriores y reversiones autorizadas."
 actions={<Button size="sm" variant="secondary" aria-expanded={abierto} onClick={()=>setAbierto(v=>!v)}>{abierto?'Cerrar':'Ver incidencias'}</Button>}/>
 {abierto&&<div className="space-y-3 p-4">
  <div className="flex flex-wrap gap-2">
   <Button size="sm" variant={vista==='alertas'?'primary':'secondary'} onClick={()=>setVista('alertas')}>Alertas</Button>
   <Button size="sm" variant={vista==='recuperacion'?'primary':'secondary'} onClick={()=>setVista('recuperacion')}>Recuperación y reversión</Button>
   <Button size="sm" variant={vista==='historicos'?'primary':'secondary'} onClick={()=>setVista('historicos')}>Comprobantes históricos</Button>
  </div>
  {vista==='alertas'?<ConciliacionIntegralPanel/>:vista==='recuperacion'?<AplicacionesPagosPanel/>:<VouchersCuotasPanel destino="HISTORICO"/>}
 </div>}</Card>;
}
