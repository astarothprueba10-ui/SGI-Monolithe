import { useEffect, useState } from 'react';
export function useConsultaPrepago<T>(consultar:(signal:AbortSignal)=>Promise<T>,revision:number) {
  const [datos,setDatos]=useState<T|null>(null);
  const [error,setError]=useState<string|null>(null);
  const [cargando,setCargando]=useState(true);
  useEffect(()=>{
    const controller=new AbortController();
    setDatos(null);setError(null);setCargando(true);
    void consultar(controller.signal).then(r=>{if(!controller.signal.aborted)setDatos(r);})
      .catch(e=>{if(!controller.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar.');})
      .finally(()=>{if(!controller.signal.aborted)setCargando(false);});
    return ()=>controller.abort();
  },[consultar,revision]);
  return {datos,error,cargando};
}
