import { InfoIcon } from 'lucide-react';
import type { CrmSituacionComercial } from '../../services/crmBackend';
import { resumenOperaciones } from '../../utils/situacionComercial';

export function ResumenOperaciones({situacion}:{situacion?:CrmSituacionComercial}){
 const resumen=resumenOperaciones(situacion);
 if(!resumen)return null;
 return <span className="mt-1 flex max-w-[164px] items-center gap-1 text-[11px] font-normal leading-4 text-brand-500" title={resumen.detalle} aria-label={resumen.detalle} tabIndex={0}>
   <InfoIcon className="h-3 w-3 shrink-0 text-brand-400" aria-hidden="true"/>
   <span className="min-w-0 truncate whitespace-nowrap">{resumen.texto}</span>
 </span>;
}
