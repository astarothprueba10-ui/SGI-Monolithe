import { supabase } from '../lib/supabase';

const API_BASE_URL = (import.meta.env.VITE_API_URL || '/cms-api').trim().replace(/\/+$/, '');

export interface ConsultaPayload {
  nombre: string;
  correo?: string;
  telefono?: string;
  idProyecto?: number;
  idPagina?: number;
  asunto?: string;
  mensaje: string;
  aceptaPrivacidad?: boolean;
}

export interface ConsultaResponse {
  idConsulta: number;
  codigo: string;
  nombre: string;
  correo?: string;
  telefono?: string;
  idProyecto?: number;
  fechaRecepcion: string;
  mensaje: string;
}

export interface PaginaDto {
  idPagina: number;
  idEstado: number;
  codigo: string;
  ruta: string;
  titulo: string;
  descripcion?: string;
  tituloSeo?: string;
  descripcionSeo?: string;
  orden: number;
  mostrarMenu: boolean;
  activo: boolean;
}

export interface ProyectoDto {
  idProyecto: number;
  codigo: string;
  nombre: string;
  descripcion?: string;
  direccion?: string;
  ubicacionReferencia?: string;
  distrito?: string;
  provincia?: string;
  departamento?: string;
  areaTotal?: number;
  latitud?: number;
  longitud?: number;
  activo: boolean;
  nombreComercial?: string;
  resumenComercial?: string;
  descripcionComercial?: string;
  destacado?: boolean;
  orden?: number;
}

/** Solo el backend valida y registra solicitudes; nunca insertar desde el navegador. */
export async function enviarConsulta(payload: ConsultaPayload): Promise<ConsultaResponse> {
  const response = await fetch(`${API_BASE_URL}/api/public/consultas`, {
    method:'POST',headers:{'Content-Type':'application/json',Accept:'application/json'},
    credentials:'omit',body:JSON.stringify(payload)
  });
  if(!response.ok) throw new Error('No se pudo confirmar la consulta');
  return await response.json();
}

export interface LeadWebPayload {
  idSolicitud:string; nombre:string; telefono:string; idProyecto?:number; idLote?:number;
  autorizaContacto:boolean; utmOrigen?:string; utmMedio?:string; utmCampana?:string;
  utmContenido?:string; utmTermino?:string;
}
export async function registrarLeadWeb(payload:LeadWebPayload):Promise<void>{
  const response=await fetch(`${API_BASE_URL}/api/public/leads`,{
    method:'POST',credentials:'omit',cache:'no-store',
    headers:{'Content-Type':'application/json',Accept:'application/json'},
    body:JSON.stringify(payload)
  });
  if(response.status===409&&payload.idLote){const body=await response.json().catch(()=>null);if(body?.loteNoDisponible===true)throw new Error('LOTE_NO_DISPONIBLE');}
  if(response.status===400)throw new Error('LEAD_DATOS_INVALIDOS');
  if(response.status===429)throw new Error('LEAD_LIMITE');
  if(!response.ok)throw new Error('LEAD_NO_CONFIRMADO');
  const data:unknown=await response.json().catch(()=>null);
  if(!data||typeof data!=='object'||!('recibido' in data)||data.recibido!==true)throw new Error('Respuesta de captación inválida');
}

/**
 * La publicación de proyectos solo la determina el backend CMS.
 * Un catálogo vacío es una respuesta válida: no se consulta inm_proyectos
 * directamente para evitar mostrar proyectos ocultos.
 */
export async function obtenerProyectosPublicos(signal?:AbortSignal): Promise<ProyectoDto[]> {
  const response = await fetch(`${API_BASE_URL}/api/public/proyectos`, {
    headers: { Accept: 'application/json' },
    cache: 'no-store', credentials:'omit', signal
  });
  if (!response.ok) throw new Error('Catálogo público: HTTP '+response.status);
  const data: unknown = await response.json();
  if (!Array.isArray(data)) throw new Error('Respuesta inválida del catálogo público');
  return data as ProyectoDto[];
}

/** Valida una ficha contra el mismo control de visibilidad del CMS. */
export async function obtenerProyectoPublicoPorCodigo(codigo: string): Promise<ProyectoDto | null> {
  const response = await fetch(
    `${API_BASE_URL}/api/public/proyectos/codigo/${encodeURIComponent(codigo)}`,
    { headers: { Accept: 'application/json' }, cache: 'no-store' }
  );
  if (response.status === 404) return null;
  if (!response.ok) throw new Error('No se pudo consultar el proyecto público');
  return await response.json() as ProyectoDto;
}

export async function obtenerPaginasPublicadas(): Promise<PaginaDto[]> {
  try {
    const response = await fetch(`${API_BASE_URL}/api/public/paginas`, {
      headers: { Accept: 'application/json' }
    });

    if (response.ok) {
      return await response.json();
    }
  } catch {
  }

  const { data, error } = await supabase
    .from('cms_paginas')
    .select('id_pagina, id_estado_publicacion, codigo, slug, titulo, descripcion, titulo_seo, descripcion_seo, orden, mostrar_menu, activo')
    .eq('activo', true)
    .order('orden', { ascending: true });

  if (error || !data) {
    return [];
  }

  return data.map((p) => ({
    idPagina: Number(p.id_pagina),
    idEstado: Number(p.id_estado_publicacion),
    codigo: p.codigo,
    ruta: p.slug,
    titulo: p.titulo,
    descripcion: p.descripcion || undefined,
    tituloSeo: p.titulo_seo || undefined,
    descripcionSeo: p.descripcion_seo || undefined,
    orden: Number(p.orden),
    mostrarMenu: Boolean(p.mostrar_menu),
    activo: Boolean(p.activo)
  }));
}

export type EstadoLotePublico='DISPONIBLE'|'RESERVADO'|'VENDIDO'|'NO_DISPONIBLE';
export interface LotePublico {idLote:number;codigo:string;numero:string;manzana:string;etapa:string;areaM2:number;estado:EstadoLotePublico}
export interface FiguraLotePublico {idLote:number;puntos:{x:number;y:number}[];etiquetaX:number|null;etiquetaY:number|null;rotacion:number}
export interface PlanoPublico {idPlano:number;nombre:string;ancho:number;alto:number;figuras:FiguraLotePublico[]}
export interface InventarioPublico {idProyecto:number;lotes:LotePublico[];planos:PlanoPublico[]}
export async function obtenerPlanoPublico(idProyecto:number,signal?:AbortSignal):Promise<InventarioPublico>{
  const response=await fetch(`${API_BASE_URL}/api/public/proyectos/${encodeURIComponent(idProyecto)}/plano`,{signal,cache:'no-store',credentials:'omit',headers:{Accept:'application/json'}});
  if(!response.ok)throw new Error('No se pudo consultar el inventario');
  const data=await response.json() as InventarioPublico;
  if(data.idProyecto!==idProyecto||!Array.isArray(data.lotes)||!Array.isArray(data.planos))throw new Error('Inventario inválido');
  return data;
}

export interface ImagenProyectoPublica {id:number;categoria:'GALERIA'|'AREA';titulo:string;detalle:string;tipo:'FOTO'|'RENDER';orden:number}
export function urlImagenProyecto(idProyecto:number,id:number):string {
  return `${API_BASE_URL}/api/public/proyectos/${idProyecto}/imagenes/${id}`;
}
export async function obtenerImagenesProyecto(idProyecto:number,signal?:AbortSignal):Promise<ImagenProyectoPublica[]>{
  const r=await fetch(`${API_BASE_URL}/api/public/proyectos/${idProyecto}/imagenes`,{signal,cache:'no-store',headers:{Accept:'application/json'},credentials:'omit'});
  if(!r.ok)throw new Error('No se pudo consultar la galería');
  const data:unknown=await r.json();if(!Array.isArray(data))throw new Error('Galería inválida');
  return data as ImagenProyectoPublica[];
}

export async function obtenerEstadoGaleria(idProyecto:number,signal?:AbortSignal):Promise<('GALERIA'|'AREA')[]>{
 const r=await fetch(API_BASE_URL+'/api/public/proyectos/'+idProyecto+'/galeria-estado',{signal,cache:'no-store',credentials:'omit',headers:{Accept:'application/json'}});
 if(!r.ok)throw new Error('No se pudo consultar el estado de la galería');
 const data:unknown=await r.json();
 if(!Array.isArray(data)||data.some(x=>x!=='GALERIA'&&x!=='AREA'))throw new Error('Estado de galería inválido');
 return data;
}
