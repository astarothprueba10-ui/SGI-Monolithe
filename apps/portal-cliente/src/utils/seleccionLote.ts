/** El identificador de la URL solo selecciona dentro del expediente devuelto por Core. */
export function rutaMiLote(idVenta:number):string {
 return '/portal/lote?venta='+encodeURIComponent(String(idVenta));
}
export function seleccionarOperacion<T extends {idVenta:number}>(operaciones:readonly T[],solicitada:string|null):T|null{
 if(solicitada===null)return operaciones[0]??null;
 if(!/^[1-9][0-9]{0,17}$/.test(solicitada))return null;
 return operaciones.find(o=>String(o.idVenta)===solicitada)??null;
}
