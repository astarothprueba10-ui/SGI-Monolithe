import { FilterIcon, ChevronDownIcon } from 'lucide-react';

export type StatusOption<T extends string> = {
  value: T; label: string; tone: 'neutral' | 'success' | 'warning' | 'danger' | 'info';
};
const tones = {
  neutral: 'border-brand-200 bg-white text-brand-800',
  success: 'border-emerald-200 bg-emerald-50 text-emerald-800',
  warning: 'border-amber-200 bg-amber-50 text-amber-800',
  danger: 'border-rose-200 bg-rose-50 text-rose-800',
  info: 'border-sky-200 bg-sky-50 text-sky-800'
};
export function SalesStatusFilter<T extends string>({value,options,onChange,label='Filtrar por estado'}:{
  value:T; options:readonly StatusOption<T>[]; onChange:(value:T)=>void; label?:string;
}){
  const selected=options.find(o=>o.value===value);
  return <div className={'relative inline-flex min-w-[145px] items-center rounded-xl border '+tones[selected?.tone??'neutral']}>
    <FilterIcon className="pointer-events-none absolute left-3 h-4 w-4" aria-hidden="true"/>
    <select aria-label={label} value={value} onChange={e=>onChange(e.target.value as T)}
      className="w-full cursor-pointer appearance-none rounded-xl bg-transparent py-2.5 pl-9 pr-8 text-xs font-semibold outline-none focus-visible:ring-2 focus-visible:ring-brand-400">
      {options.map(o=><option key={o.value} value={o.value}>{o.label}</option>)}
    </select>
    <ChevronDownIcon className="pointer-events-none absolute right-3 h-3.5 w-3.5" aria-hidden="true"/>
  </div>;
}
