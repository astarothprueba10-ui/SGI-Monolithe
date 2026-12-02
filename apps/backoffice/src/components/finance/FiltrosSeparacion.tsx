import {useState} from 'react';
import {Select,Input} from '../ui/Field';
export const metodosSeparacion=[['TODOS','Todos los métodos'],['EFECTIVO','Efectivo'],['TRANSFERENCIA','Transferencia bancaria'],['DEPOSITO','Depósito bancario'],['YAPE_PLIN','Yape / Plin'],['OTRO','Otro']] as const;
export function useFiltrosSeparacion(){
 const [metodo,setMetodo]=useState('TODOS');
 const [desde,setDesde]=useState('');
 const [hasta,setHasta]=useState('');
 return {metodo,setMetodo,desde,setDesde,hasta,setHasta,invalido:Boolean(desde&&hasta&&desde>hasta)};
}
export function FiltrosSeparacion({f,onChange,fechaLabel}:{f:ReturnType<typeof useFiltrosSeparacion>;onChange:()=>void;fechaLabel:string}){
 return <div className="flex flex-wrap items-end gap-3">
  <label className="text-xs text-brand-600">Método de pago
   <Select value={f.metodo} onChange={e=>{f.setMetodo(e.target.value);onChange();}}>{metodosSeparacion.map(([codigo,nombre])=><option key={codigo} value={codigo}>{nombre}</option>)}</Select>
  </label>
  <label className="text-xs text-brand-600">{fechaLabel} desde<Input type="date" value={f.desde} onChange={e=>{f.setDesde(e.target.value);onChange();}}/></label>
  <label className="text-xs text-brand-600">{fechaLabel} hasta<Input type="date" value={f.hasta} onChange={e=>{f.setHasta(e.target.value);onChange();}}/></label>
  <button type="button" className="text-xs font-medium text-brand-700 underline" onClick={()=>{f.setMetodo('TODOS');f.setDesde('');f.setHasta('');onChange();}}>Limpiar método y fechas</button>
  {f.invalido&&<p role="alert" className="w-full text-xs text-rose-700">La fecha inicial no puede ser posterior a la final.</p>}
 </div>;
}
