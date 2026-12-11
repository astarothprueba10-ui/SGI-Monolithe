export interface SomosInicio { titulo: string; subtitulo: string; contenido: string }
export function extraerSomosInicio(datos: unknown): SomosInicio | null {
  if (!datos || typeof datos !== 'object' || !('codigo' in datos) || datos.codigo !== 'INICIO' || !('secciones' in datos) || !Array.isArray(datos.secciones)) return null;
  const matches = datos.secciones.filter((s: unknown) => s && typeof s === 'object' && 'codigo' in s && s.codigo === 'INICIO_SOMOS');
  if (matches.length !== 1) return null;
  const { titulo, subtitulo, contenido } = matches[0];
  if (typeof titulo !== 'string' || typeof subtitulo !== 'string' || typeof contenido !== 'string' || !titulo.trim() || !subtitulo.trim() || !contenido.trim() || titulo.length > 180 || subtitulo.length > 255 || contenido.length > 500) return null;
  return { titulo, subtitulo, contenido };
}
export async function obtenerSomosInicio(signal: AbortSignal): Promise<SomosInicio | null> {
  const apiBase = import.meta.env.VITE_API_URL || 'http://localhost:8082';
  const response = await fetch(apiBase.replace(/\/+$/, '') + '/api/public/paginas/contenido/codigo/INICIO', { headers: { Accept: 'application/json' }, cache: 'no-store', credentials: 'omit', signal });
  if (!response.ok) throw new Error('No se pudo consultar la presentación institucional');
  return extraerSomosInicio(await response.json());
}
