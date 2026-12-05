import {CobrosVentasPendientesPanel} from './CobrosVentasPendientesPanel';
export function VentasFinanzasPanel({onCambio}:{onCambio?:()=>void}={}){
 return <CobrosVentasPendientesPanel onCambio={onCambio}/>;
}
