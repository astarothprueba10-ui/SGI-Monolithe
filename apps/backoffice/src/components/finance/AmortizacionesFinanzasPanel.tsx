import {useState} from 'react';
import {BandejaOperacionesPrepago} from './BandejaOperacionesPrepago';
export function AmortizacionesFinanzasPanel(){
 const [revision,setRevision]=useState(0);
 return <BandejaOperacionesPrepago revision={revision} onRefresh={()=>setRevision(v=>v+1)}/>;
}
