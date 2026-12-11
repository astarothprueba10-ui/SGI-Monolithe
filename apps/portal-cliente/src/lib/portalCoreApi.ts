import { ApiError } from './apiClient';
import { withPortalCredentials } from './portalCredentials';

/** El cliente nunca consulta funciones financieras con la clave pública de Supabase. */
const coreBaseUrl =
  import.meta.env.VITE_CORE_API_URL ?? '/api/core';

async function sendToCore<T>(
  path: string, method: 'GET' | 'POST', token: string,
  body?: Record<string, unknown>, signal?: AbortSignal
): Promise<T> {
  const response = await fetch(`${coreBaseUrl}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: 'application/json',
      // Evitar cabeceras no permitidas en el preflight CORS entre dominios.
      // La petición usa fetch(cache: 'no-store') y Core responde no-store.
      ...(body ? { 'Content-Type': 'application/json' } : {})
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
    signal,
    cache: 'no-store',
    credentials: 'omit'
  });
  return readCoreResponse<T>(response,path);
}

async function readCoreResponse<T>(response: Response,path: string): Promise<T> {
  const contentType = response.headers.get('content-type') ?? '';
  const data: unknown = contentType.includes('application/json')
    ? await response.json()
    : await response.text();

  if (!response.ok) {
    const detalle=path.startsWith('/portal-cliente/prepagos/')&&response.status===409&&typeof data==='object'&&data!==null&&'message' in data&&typeof data.message==='string'?data.message:null;
    throw new ApiError(
      response.status,
      response.status === 401
        ? 'La sesión expiró. Ingrese nuevamente.'
        : response.status === 403
          ? 'Su cuenta no tiene acceso autorizado a esta operación.'
          : response.status === 409
            ? detalle ?? 'No se pudo registrar: verifique el saldo, número de operación o archivo cargado.'
            : response.status === 400
              ? 'Revise los datos del comprobante y vuelva a intentarlo.'
              : 'No fue posible completar la solicitud. Inténtelo nuevamente.',
      data
    );
  }
  if (!contentType.includes('application/json')) throw new ApiError(502, 'El servidor no devolvió una respuesta válida.');
  return data as T;
}

export async function portalCoreGet<T>(
  path: string, signal?: AbortSignal
): Promise<T> {
  return withPortalCredentials(token => sendToCore<T>(path, 'GET', token, undefined, signal));
}

export async function portalCorePost<T>(
  path: string, body: Record<string, unknown>, signal?: AbortSignal
): Promise<T> {
  return withPortalCredentials(token => sendToCore<T>(path, 'POST', token, body, signal));
}
