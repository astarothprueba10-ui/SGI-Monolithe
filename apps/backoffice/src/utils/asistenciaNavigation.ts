import type { RoleName } from '../types';

/** La administración de jornadas exige tanto el rol como el permiso vigente. */
export function puedeGestionarHorarios(roles: readonly RoleName[], permiso: boolean): boolean {
  return permiso && roles.some(rol => rol === 'Gerencia' || rol === 'RRHH');
}
