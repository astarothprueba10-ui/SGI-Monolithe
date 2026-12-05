import {Bar,BarChart,CartesianGrid,Cell,Pie,PieChart,ResponsiveContainer,Tooltip,XAxis,YAxis} from 'recharts';
import {Card,CardHeader} from '../ui/Card';
import type {CrmHistorialFinanciero} from '../../services/crmBackend';
const colores=['#138A66','#356CB6','#E6A33D','#CE5360','#7F68B5','#22A6B3','#8B9BB0'];
const dinero=(n:number,m:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:m}).format(n);
export function FinanzasGraficos({datos,tab,moneda}:{datos:CrmHistorialFinanciero;tab:string;moneda:string}){
 const config=tab==='movimientos'?[['ingresosProyecto','Ingresos por proyecto','pie'],['egresosFuente','Egresos por fuente','pie']]:tab==='ingresos'?[['ventasProyecto','Ventas por proyecto','bar'],['separacionesProyecto','Separaciones por proyecto','bar'],['ingresosCuenta','Ingresos por cuenta receptora','pie']]:[['egresosFuente','Fuentes de egresos','bar'],['egresosCuenta','Egresos por cuenta utilizada','pie']];
 return <div className={'grid gap-3 '+(tab==='ingresos'?'lg:grid-cols-3':'lg:grid-cols-2')}>
 {config.map(([grupo,titulo,tipo])=>{
  const items=(datos.graficos??[]).filter(x=>x.grupo===grupo).map(x=>({...x,monto:Number(x.monto)}));
  const total=items.reduce((n,x)=>n+x.monto,0);const positivos=items.filter(x=>x.monto>0);
  const descripcion=grupo==='ventasProyecto'?'Cobros confirmados de ventas, incluidas iniciales y cuotas; excluye separaciones.':grupo==='ingresosCuenta'?'Movimientos de caja confirmados y cobros aún sin conciliación de cuenta.':'Importes confirmados del período seleccionado.';
  return <Card key={grupo} className="min-w-0"><CardHeader title={titulo} description={descripcion}/>
   <div className="p-4">
    {total>0&&tipo==='pie'?<div className="h-[240px] min-w-0"><ResponsiveContainer width="100%" height="100%"><PieChart margin={{top:12,right:12,bottom:12,left:12}}><Pie data={positivos} dataKey="monto" nameKey="nombre" cx="50%" cy="50%" outerRadius="88%" labelLine={false} label={({cx,cy,midAngle,outerRadius,percent})=>{const p=percent??0;if(p<.065)return null;const ang=-(midAngle??0)*Math.PI/180;const r=Number(outerRadius)*.64;return <text x={Number(cx)+r*Math.cos(ang)} y={Number(cy)+r*Math.sin(ang)} fill="#FFFFFF" textAnchor="middle" dominantBaseline="central" fontSize={12} fontWeight={700} stroke="#17365D" strokeWidth={.35} paintOrder="stroke">{Math.round(p*100)}%</text>;}}>{positivos.map((x,i)=><Cell key={x.nombre} fill={colores[i%colores.length]}/>)}</Pie><Tooltip formatter={(v:number)=>dinero(v,moneda)}/></PieChart></ResponsiveContainer></div>:tipo==='bar'&&items.length?<div style={{height:Math.max(190,items.length*42+40)}}><ResponsiveContainer width="100%" height="100%"><BarChart layout="vertical" data={items} margin={{left:8,right:12,top:4,bottom:4}}><CartesianGrid horizontal={false} stroke="#E5EDF5"/><XAxis type="number" domain={[0,'auto']} tick={{fontSize:10}}/><YAxis type="category" dataKey="nombre" width={125} tick={{fontSize:10}}/><Tooltip formatter={(v:number)=>dinero(v,moneda)}/><Bar dataKey="monto" name="Importe" fill={grupo==='egresosFuente'?'#CE5360':'#138A66'} radius={[0,4,4,0]} maxBarSize={22}/></BarChart></ResponsiveContainer></div>:<p className="py-10 text-center text-xs text-brand-500">Sin movimientos confirmados en este período.</p>}
    <div className="space-y-2">{(tipo==='pie'?positivos:items).map((x,i)=><div key={x.nombre} className="flex items-start gap-2 text-xs"><span className="mt-1 h-2 w-2 shrink-0 rounded-full" style={{background:tipo==='pie'?colores[i%colores.length]:grupo==='egresosFuente'?'#CE5360':'#138A66'}}/><span className="min-w-0 flex-1 break-words">{x.nombre}</span><span className="shrink-0 text-right font-medium tabular-nums">{dinero(x.monto,moneda)}{tipo==='pie'&&total>0&&<small className="block text-brand-500">{(x.monto/total*100).toFixed(1)}%</small>}</span></div>)}</div>
    {grupo==='ingresosCuenta'&&datos.resumen&&Math.abs(total-datos.resumen.confirmado)>.005&&<p className="mt-3 text-xs text-amber-700">La distribución por cuenta no coincide con los cobros confirmados; requiere conciliación.</p>}
   </div></Card>;
 })}
 </div>;
}
