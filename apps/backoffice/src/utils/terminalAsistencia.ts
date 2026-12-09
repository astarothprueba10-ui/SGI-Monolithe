// Credencial aleatoria vinculada a este perfil del navegador, no a hardware inmutable.
const prefijo='monolithe_asistencia_terminal_v1:';
export function credencialTerminal(id:number):string|null{
 try{const valor=localStorage.getItem(prefijo+id);return valor&&/^[a-f0-9]{64}$/.test(valor)?valor:null;}catch{return null;}
}
export function guardarTerminal(id:number,credencial:string){localStorage.setItem(prefijo+id,credencial);}
export function olvidarTerminal(id:number){try{localStorage.removeItem(prefijo+id);}catch{/* el servidor ya revocó */}}
export async function crearCredencialTerminal(){
 if(!window.isSecureContext||!window.crypto?.subtle)throw new Error('Usa HTTPS o localhost para autorizar un terminal.');
 // Detecta almacenamiento bloqueado antes de solicitar MFA.
 const prueba=prefijo+'prueba';localStorage.setItem(prueba,'1');localStorage.removeItem(prueba);
 const hex=(b:Uint8Array)=>Array.from(b,v=>v.toString(16).padStart(2,'0')).join('');
 const credencial=hex(crypto.getRandomValues(new Uint8Array(32)));
 const huella=hex(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(credencial))));
 return {credencial,huella};
}
