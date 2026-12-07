import {useEffect,useRef,useState} from 'react';
import {Landmark,Smartphone,Wallet,Copy,Check} from 'lucide-react';
import {Card,CardHeader} from '../ui/Card';
import type {PortalCuentaReceptora} from '../../types/portal-vouchers';

export function variantesCuenta(c:PortalCuentaReceptora):{clave:string;cuenta:PortalCuentaReceptora}[]{
 const nombres=c.tipo==='BILLETERA_DIGITAL'&&/yape/i.test(c.entidad)&&/plin/i.test(c.entidad)?['Yape','Plin']:[c.entidad];
 return nombres.map(n=>({clave:String(c.idCuenta)+(nombres.length>1?':'+n:''),cuenta:{...c,entidad:n}}));
}
export function MarcaCuenta({cuenta:c}:{cuenta:PortalCuentaReceptora}){
 const entidad=c.entidad.toLowerCase();
 const marca=entidad==='bcp'?['BCP','bg-[#064e9b] text-white']:entidad==='bbva'?['BBVA','bg-[#004481] text-white']:entidad==='interbank'?['Interbank','bg-[#008b52] text-white']:entidad.includes('nación')?['BN','bg-[#be2431] text-white']:entidad==='yape'?['Yape','bg-[#632580] text-white']:entidad==='plin'?['Plin','bg-[#007e70] text-white']:null;
 const Icon=c.tipo==='CAJA'?Wallet:c.tipo==='BANCO'?Landmark:Smartphone;
 return <span className={'inline-flex min-h-10 shrink-0 items-center justify-center rounded-lg px-3 py-2 text-sm font-black '+(marca?marca[1]:'bg-slateux-100 text-ink-800')}>{marca?marca[0]:<Icon className="h-5 w-5"/>}</span>;
}
function Copiar({valor,label}:{valor:string;label:string}){
 const [copiado,setCopiado]=useState(false),[error,setError]=useState(false);
 const timer=useRef<ReturnType<typeof setTimeout>|null>(null);
 useEffect(()=>()=>{if(timer.current)clearTimeout(timer.current)},[]);
 return <button type="button" aria-label={'Copiar '+label} className="inline-flex shrink-0 items-center gap-1 rounded-md border border-slateux-200 bg-white px-2 py-1.5 text-xs font-semibold text-ink-800 hover:bg-brass-50" onClick={async()=>{try{await navigator.clipboard.writeText(valor);setCopiado(true);setError(false);if(timer.current)clearTimeout(timer.current);timer.current=setTimeout(()=>setCopiado(false),2200)}catch{setCopiado(false);setError(true);if(timer.current)clearTimeout(timer.current);timer.current=setTimeout(()=>setError(false),2200)}}}>{copiado?<Check className="h-4 w-4 text-success-700"/>:<Copy className="h-4 w-4"/>}{error?'Copia manual':copiado?'Copiado':'Copiar'}</button>;
}
export function CuentasParaPago({cuentas}:{cuentas:PortalCuentaReceptora[]}){
 const visibles=cuentas.filter(c=>c.tipo!=='CAJA'&&c.numero).flatMap(variantesCuenta);
 return <Card as="section"><CardHeader title="¿Dónde realizar tu pago?" description="Cuentas receptoras autorizadas · verifica el titular antes de transferir." icon={<Landmark className="h-5 w-5 text-brass-600"/>}/>
 <div className="flex flex-wrap gap-3 p-4">{!visibles.length?<p className="text-sm text-slateux-600">No hay cuentas bancarias o billeteras publicables en este entorno. Consulta con Monolithe antes de transferir.</p>:visibles.map(({clave,cuenta:c})=><article key={clave} className="min-w-0 flex-[1_1_245px] rounded-xl border border-slateux-200 bg-white p-4 shadow-sm">
 <div className="flex items-center gap-3"><MarcaCuenta cuenta={c}/><div className="min-w-0"><p className="break-words font-semibold text-ink-800">{c.entidad}</p><p className="text-xs text-slateux-600">{c.moneda==='PEN'?'Soles':c.moneda}</p></div></div>
 {c.esEnsayo&&<p className="mt-1 text-xs text-slateux-600">Datos de ensayo · no transferir</p>}
 {c.titular&&<p className="mt-3 break-words text-xs text-slateux-600">Titular: {c.titular}</p>}
 {c.numero&&<div className="mt-3"><p className="text-xs text-slateux-500">{c.tipo==='BANCO'?'Número de cuenta':'Celular '+c.entidad}</p><div className="mt-1 flex flex-wrap items-center justify-between gap-2"><span className="break-all font-semibold tabular-nums text-ink-800">{c.numero}</span><Copiar valor={c.numero} label="número de cuenta"/></div></div>}
 {c.cci&&<div className="mt-3 border-t border-slateux-100 pt-2"><p className="text-xs text-slateux-500">CCI</p><div className="mt-1 flex flex-wrap items-center justify-between gap-2"><span className="break-all text-xs font-semibold tabular-nums">{c.cci}</span><Copiar valor={c.cci} label="CCI"/></div></div>}</article>)}</div></Card>;
}
export function SeleccionarCuenta({cuentas,metodo,value,onChange}:{cuentas:PortalCuentaReceptora[];metodo:string;value:string;onChange:(v:string)=>void}){
 const compatibles=cuentas.filter(c=>c.metodos.includes(Number(metodo))).flatMap(variantesCuenta);
 return <div className="space-y-2"><p className="text-xs font-semibold text-slateux-600">¿A qué cuenta enviaste el dinero?</p>
 {!metodo?<p className="text-sm text-slateux-500">Selecciona primero el medio de pago.</p>:!compatibles.length?<p role="status" className="text-sm text-slateux-600">No hay cuentas autorizadas para este medio.</p>:<div className="flex flex-wrap gap-2">{compatibles.map(({clave,cuenta:c})=><label key={clave} className={'flex min-w-0 flex-[1_1_190px] cursor-pointer items-center gap-3 rounded-xl border p-3 '+(value===clave?'border-brass-500 bg-brass-50':'border-slateux-200 bg-white')}><MarcaCuenta cuenta={c}/><span className="min-w-0 flex-1"><span className="block break-words text-sm font-semibold">{c.entidad}</span><span className="block break-all text-xs text-slateux-600">{c.numero??c.nombre}{c.esEnsayo?' · Ensayo, no transferir':''}</span></span><input type="radio" name="cuenta-receptora" required checked={value===clave} onChange={()=>onChange(clave)}/></label>)}</div>}</div>;
}
