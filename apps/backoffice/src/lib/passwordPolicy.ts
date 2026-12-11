/** Reproduce la política de PasswordPolicyService (Java): unidades UTF-16, letras y dígitos Unicode. */
export function evaluarContrasena(value: string) {
  const chars = value.split('');
  const requisitos = [
    { nombre: 'entre 8 y 72 caracteres', cumple: value.length >= 8 && value.length <= 72 },
    { nombre: 'una mayúscula', cumple: chars.some(c => /\p{Uppercase}/u.test(c)) },
    { nombre: 'una minúscula', cumple: chars.some(c => /\p{Lowercase}/u.test(c)) },
    { nombre: 'un número', cumple: chars.some(c => /\p{Nd}/u.test(c)) },
    { nombre: 'un carácter especial', cumple: chars.some(c => !/[\p{L}\p{Nd}]/u.test(c)) }
  ];
  const faltantes = requisitos.filter(r => !r.cumple).map(r => r.nombre);
  const cumplidos = requisitos.length - faltantes.length;
  return { valido: faltantes.length === 0, cumplidos, faltantes, total: requisitos.length };
}
export type IndicadorContrasena = {
  progreso: number;
  tono: 'neutral' | 'danger' | 'warning' | 'success';
  texto: string;
};
export function indicadorContrasena(value: string): IndicadorContrasena {
  if (!value) return { progreso: 0, tono: 'neutral', texto: 'Por completar' };
  const r = evaluarContrasena(value);
  return { progreso: r.cumplidos / r.total * 100,
    tono: r.valido ? 'success' : r.cumplidos >= 3 ? 'warning' : 'danger',
    texto: r.valido ? 'Cumple' : r.cumplidos >= 3 ? 'Casi cumple' : 'No cumple' };
}
export function indicadorConfirmacion(value: string, confirmacion: string): IndicadorContrasena {
  if (!confirmacion) return { progreso: 0, tono: 'neutral', texto: 'Por confirmar' };
  if (value !== confirmacion) return { progreso: 33, tono: 'danger', texto: 'No coinciden' };
  const r = evaluarContrasena(value);
  if (!r.valido) return { progreso: 66, tono: 'warning', texto: 'Coinciden, faltan requisitos' };
  return { progreso: 100, tono: 'success', texto: 'Coinciden y cumplen' };
}
export function errorNuevaContrasena(value: string): string | null {
  const r = evaluarContrasena(value);
  if (value.length < 8 || value.length > 72) return 'La nueva contraseña debe tener entre 8 y 72 caracteres.';
  if (!r.valido) return 'La contraseña debe contener mayúscula, minúscula, número y carácter especial.';
  return null;
}
