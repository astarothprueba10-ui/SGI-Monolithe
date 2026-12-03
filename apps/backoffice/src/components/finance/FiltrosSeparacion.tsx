import {useState,type ReactNode} from 'react';
import {RefreshCwIcon} from 'lucide-react';
import {Select,Input,SearchInput} from '../ui/Field';

export const metodosSeparacion=[['TODOS','Todos los métodos'],['EFECTIVO','Efectivo'],['TRANSFERENCIA','Transferencia bancaria'],['DEPOSITO','Depósito bancario'],['YAPE_PLIN','Yape / Plin'],['OTRO','Otro']] as const;
export function useFiltrosSeparacion(){
 const [proyecto,setProyecto]=useState('');
 const [proyectos,setProyectos]=useState<{id:number;nombre:string}[]>([]);
 const [metodo,setMetodo]=useState('TODOS');
 const [cuenta,setCuenta]=useState('');
 const [cuentas,setCuentas]=useState<{id:number;nombre:string}[]>([]);
 const [desde,setDesde]=useState('');
 const [hasta,setHasta]=useState('');
 return {proyecto,setProyecto,proyectos,setProyectos,metodo,setMetodo,cuenta,setCuenta,cuentas,setCuentas,desde,setDesde,hasta,setHasta,invalido:Boolean(desde&&hasta&&desde>hasta)};
}

type Props={
 f:ReturnType<typeof useFiltrosSeparacion>;
 onChange:()=>void;
 onReset:()=>void;
 fechaLabel:string;
 search:string;
 onSearchChange:(value:string)=>void;
 searchLabel:string;
 placeholder:string;
 estado?:ReactNode;
 tipoAbono?:ReactNode;
 mostrarCuenta?:boolean;
};

export function FiltrosSeparacion({f,onChange,onReset,fechaLabel,search,onSearchChange,searchLabel,placeholder,estado,tipoAbono,mostrarCuenta=false}:Props){
 const reset=()=>{
  f.setProyecto('');f.setMetodo('TODOS');f.setCuenta('');f.setDesde('');f.setHasta('');
  onReset();
 };
 const fechas=<>
  <div className="flex min-w-0 flex-1 items-center gap-2 sm:flex-none">
   <span className="shrink-0 text-xs text-brand-600">Desde</span>
   <Input className="min-w-0 sm:w-[150px]" type="date" aria-label={fechaLabel+' desde'} value={f.desde} onChange={e=>{f.setDesde(e.target.value);onChange();}}/>
  </div>
  <div className="flex min-w-0 flex-1 items-center gap-2 sm:flex-none">
   <span className="shrink-0 text-xs text-brand-600">Hasta</span>
   <Input className="min-w-0 sm:w-[150px]" type="date" aria-label={fechaLabel+' hasta'} value={f.hasta} onChange={e=>{f.setHasta(e.target.value);onChange();}}/>
  </div>
  <button type="button" aria-label="Restablecer filtros y recargar" title="Restablecer filtros y recargar"
    className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-md border border-brand-200 bg-white text-brand-700 hover:bg-brand-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-500 sm:h-9 sm:w-9"
    onClick={reset}><RefreshCwIcon className="h-4 w-4" aria-hidden="true"/></button>
 </>;
 return <div className="space-y-3">
  <div className="flex flex-wrap items-center gap-3">
   <SearchInput className="w-full sm:min-w-[180px] sm:flex-1" label={searchLabel} placeholder={placeholder} value={search} onValueChange={onSearchChange}/>
   <Select className="w-full sm:w-[190px] sm:shrink-0" aria-label="Proyecto" value={f.proyecto} onChange={e=>{f.setProyecto(e.target.value);onChange();}}>
    <option value="">Todos los proyectos</option>
    {f.proyectos.map(p=><option key={p.id} value={String(p.id)}>{p.nombre}</option>)}
   </Select>
   {tipoAbono}
   <Select className="w-full sm:w-[185px] sm:shrink-0" aria-label="Método de pago" value={f.metodo} onChange={e=>{f.setMetodo(e.target.value);onChange();}}>
    {metodosSeparacion.map(([codigo,nombre])=><option key={codigo} value={codigo}>{nombre}</option>)}
   </Select>
   {mostrarCuenta&&<Select className="w-full sm:w-[190px] sm:shrink-0" aria-label="Cuenta receptora" value={f.cuenta} onChange={e=>{f.setCuenta(e.target.value);onChange();}}><option value="">Todas las cuentas</option>{f.cuentas.map(c=><option key={c.id} value={String(c.id)}>{c.nombre}</option>)}</Select>}
   {estado}
  </div>
  <div className="flex flex-wrap items-center gap-3">{fechas}</div>
  {f.invalido&&<p role="alert" className="text-xs text-rose-700">La fecha inicial no puede ser posterior a la final.</p>}
 </div>;
}
