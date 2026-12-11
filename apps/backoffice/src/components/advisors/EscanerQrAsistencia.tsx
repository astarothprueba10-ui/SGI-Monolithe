import {useEffect,useRef,useState} from 'react';
import {Camera} from 'lucide-react';
import {Modal} from '../ui/Modal';
import {Button} from '../ui/Button';
import {codigoQrAsistencia} from '../../utils/qrAsistencia';

export function EscanerQrAsistencia({onClose,onCodigo}:{onClose:()=>void;onCodigo:(codigo:string)=>void}){
 const video=useRef<HTMLVideoElement>(null),acciones=useRef({onClose,onCodigo});
 const [error,setError]=useState(''),[estado,setEstado]=useState('Solicitando acceso a la cámara…');
 acciones.current={onClose,onCodigo};
 useEffect(()=>{
  let cancelado=false,stream:MediaStream|undefined,timer:number|undefined;
  const v=video.current;
  function detener(){
   cancelado=true;if(timer!==undefined)window.clearTimeout(timer);
   stream?.getTracks().forEach(t=>t.stop());if(v)v.srcObject=null;
  }
  function visibilidad(){if(document.hidden){detener();acciones.current.onClose();}}
  document.addEventListener('visibilitychange',visibilidad);
  const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d',{willReadFrequently:true});
  async function iniciar(){
   try{
    if(!window.isSecureContext||!navigator.mediaDevices?.getUserMedia)throw new Error('La cámara requiere HTTPS o localhost y un navegador compatible.');
    if(!v||!ctx)throw new Error('No se pudo preparar el lector QR.');
    const media=await navigator.mediaDevices.getUserMedia({audio:false,video:{facingMode:{ideal:'environment'},width:{ideal:1280},height:{ideal:720}}});
    if(cancelado){media.getTracks().forEach(t=>t.stop());return;}
    stream=media;v.srcObject=media;await v.play();
    const {default:jsQR}=await import('jsqr');if(cancelado)return;
    setEstado('Apunta al QR vigente de la sede.');
    function leer(){
     if(cancelado||!v||!ctx)return;
     try{
      if(v.readyState>=2&&v.videoWidth&&v.videoHeight){
       const escala=Math.min(1,960/Math.max(v.videoWidth,v.videoHeight));
       canvas.width=Math.max(1,Math.round(v.videoWidth*escala));canvas.height=Math.max(1,Math.round(v.videoHeight*escala));
       ctx.drawImage(v,0,0,canvas.width,canvas.height);
       const img=ctx.getImageData(0,0,canvas.width,canvas.height);
       const lectura=jsQR(img.data,img.width,img.height,{inversionAttempts:'attemptBoth'});
       if(lectura){
        const codigo=codigoQrAsistencia(lectura.data,window.location.origin);
        if(codigo){detener();acciones.current.onCodigo(codigo);return;}
        setEstado('QR no reconocido. Apunta al QR vigente de Control de asistencia, abierto en el mismo dominio del Backoffice.');
       }else{
        setEstado('Apunta al QR vigente de la sede.');
       }
      }
      timer=window.setTimeout(leer,160);
     }catch{detener();setError('No se pudo leer la cámara. Puedes cerrar y pegar el código.');}
    }
    leer();
   }catch(e){
    if(cancelado)return;detener();
    const nombre=e instanceof Error?e.name:'';
    setError(nombre==='NotAllowedError'?'Permite el acceso a la cámara en el navegador y vuelve a intentarlo.':nombre==='NotFoundError'?'No se encontró una cámara disponible.':nombre==='NotReadableError'?'La cámara está ocupada o no se puede iniciar.':e instanceof Error?e.message:'No se pudo abrir la cámara.');
   }
  }
  void iniciar();
  return()=>{document.removeEventListener('visibilitychange',visibilidad);detener();};
 },[]);
 return <Modal open title="Escanear QR de asistencia" description="Usa la cámara de tu dispositivo. No se guardan ni envían imágenes." onClose={onClose} footer={<Button onClick={onClose}>Cancelar</Button>}>
  <div className="space-y-3"><div className="relative overflow-hidden rounded-xl bg-brand-900"><video ref={video} autoPlay playsInline muted aria-label="Vista previa de la cámara" className="aspect-square w-full object-contain sm:aspect-[4/3]"/>{!error&&<div aria-hidden="true" className="pointer-events-none absolute left-1/2 top-1/2 aspect-square w-[65%] -translate-x-1/2 -translate-y-1/2 rounded-xl border-2 border-accent-400"/>}</div>
  {error?<p role="alert" className="rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{error} Puedes usar el código manual.</p>:<p role="status" className="flex items-center gap-2 text-sm text-brand-700"><Camera className="h-4 w-4"/>{estado}</p>}
  <p className="text-xs text-brand-600">La cámara se apaga al detectar el código, cancelar o salir de la pantalla. Luego confirma la marcación para verificar tu ubicación.</p></div>
 </Modal>;
}
