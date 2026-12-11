import type { IndicadorContrasena } from '../../lib/passwordPolicy';
const tonos = {
  neutral: { barra: 'bg-brand-200', texto: 'text-brand-400' },
  danger: { barra: 'bg-rose-500', texto: 'text-rose-700' },
  warning: { barra: 'bg-amber-400', texto: 'text-amber-700' },
  success: { barra: 'bg-emerald-500', texto: 'text-emerald-700' }
} as const;

export function PasswordCompliance({ id, indicador, etiqueta }: {
  id: string;
  indicador: IndicadorContrasena;
  etiqueta: string;
}) {
  const tono = tonos[indicador.tono];
  return <div id={id} className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
    <div role="progressbar" aria-label={etiqueta} aria-valuemin={0} aria-valuemax={100}
      aria-valuenow={Math.round(indicador.progreso)} aria-valuetext={indicador.texto}
      className="h-1.5 min-w-[70px] flex-1 overflow-hidden rounded-full bg-brand-100">
      <div className={'h-full rounded-full motion-safe:transition-all motion-safe:duration-200 '+tono.barra}
        style={{width: indicador.progreso+'%'}} />
    </div>
    <span className={'text-[11px] font-medium '+tono.texto} aria-live="polite">{indicador.texto}</span>
  </div>;
}
