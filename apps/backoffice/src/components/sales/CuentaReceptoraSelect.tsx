import {useEffect,useState} from 'react';
import {Select} from '../ui/Field';
import {crmBackend,type CrmCuentasVenta} from '../../services/crmBackend';
export const tipoCuentaParaMetodo=(metodo:string)=>metodo==='EFECTIVO'?'CAJA':metodo==='YAPE_PLIN'?'BILLETERA_DIGITAL':['TRANSFERENCIA','DEPOSITO'].includes(metodo)?'BANCO':null;
export const cuentasCompatibles=(cuentas:CrmCuentasVenta['cuentas'],metodo:string,moneda='PEN')=>cuentas.filter(c=>c.tipo===tipoCuentaParaMetodo(metodo)&&c.moneda===moneda);
export function useCuentasComerciales(activo=true){
 const [cuentas,setCuentas]=useState<CrmCuentasVenta['cuentas']>([]),[cargando,setCargando]=useState(false),[error,setError]=useState('');
 useEffect(()=>{if(!activo)return;let vivo=true;setCargando(true);setError('');void crmBackend.cuentasReceptorasComercial().then(r=>{if(vivo)setCuentas(r.cuentas);}).catch(e=>{if(vivo){setCuentas([]);setError(e instanceof Error?e.message:'No se pudieron consultar las cuentas.');}}).finally(()=>{if(vivo)setCargando(false);});return()=>{vivo=false;};},[activo]);
 return {cuentas,cargando,error};
}
export function CuentaReceptoraSelect({cuentas,metodo,valor,onChange,disabled,error,cargando,moneda='PEN'}:{cuentas:CrmCuentasVenta['cuentas'];metodo:string;valor:number|null|undefined;onChange:(v:number|null)=>void;disabled?:boolean;error?:string;cargando?:boolean;moneda?:string}){
 const opciones=cuentasCompatibles(cuentas,metodo,moneda);
 return <label className="block min-w-0 text-xs font-medium text-brand-700">Cuenta receptora *
  <Select className="mt-1 w-full" value={valor?String(valor):''} disabled={disabled||cargando} onChange={e=>onChange(e.target.value?Number(e.target.value):null)}>
   <option value="">{cargando?'Consultando cuentas…':'Seleccionar cuenta receptora'}</option>
   {opciones.map(c=><option key={c.idCuenta} value={c.idCuenta}>{c.nombre}{c.terminaEn?' · •••• '+c.terminaEn:''} · {c.moneda}</option>)}
  </Select>
  {error?<p role="alert" className="mt-1 text-xs text-rose-700">{error}</p>:!cargando&&!opciones.length?<p className="mt-1 text-xs text-amber-800">No hay cuentas activas compatibles con este método.</p>:null}
 </label>;
}
