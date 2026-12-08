import {textoAtencion} from '../../utils/estadoFinancieroPrepago';
import type {AtencionPrepago} from '../../types/portal-prepago';
export function descargarResumenAtencion(a:AtencionPrepago,codigoVenta:string) {
 const url=URL.createObjectURL(new Blob([textoAtencion(a,codigoVenta)],{type:'text/plain;charset=utf-8'}));
 const link=document.createElement('a');link.href=url;link.download='monolithe-atencion-'+a.idSolicitud+'.txt';
 document.body.appendChild(link);link.click();link.remove();
 window.setTimeout(()=>URL.revokeObjectURL(url),1000);
}
