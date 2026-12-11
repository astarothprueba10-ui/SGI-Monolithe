import type { AvailablePerson, PersonaRelacion, SecurityRole } from '../../services/securityApi';
import type { Permission, RoleName } from '../../types';
import { puedeAdministrarCuentas } from '../../lib/securityAccess.ts';

export const CODIGO_ROL_CLIENTE = 'CLIENTE';

export interface InitialRolePolicy {
  esTrabajador: boolean;
  esCliente: boolean;
  relacionesValidas: boolean;
  rolesInternosDisponibles: SecurityRole[];
  rolesInternosSeleccionados: string[];
  rolClienteDisponible: boolean;
  codigosRolesEfectivos: string[];
  rolesValidos: boolean;
}

export function personasUnicasPorId<T extends Pick<AvailablePerson, 'idPersona'>>(
  personas: T[]
): T[] {
  return [...new Map(personas.map((persona) => [persona.idPersona, persona])).values()];
}

export function alternarRolSeleccionado(seleccionados: string[], codigo: string): string[] {
  return seleccionados.includes(codigo)
    ? seleccionados.filter((actual) => actual !== codigo)
    : [...seleccionados, codigo];
}

export function puedeAsignarRolesInternosProtegidos(
  rolesActuales: readonly RoleName[],
  permisos: ReadonlySet<Permission>
): boolean {
  return puedeAdministrarCuentas(rolesActuales, permisos, [
    'users.create',
    'users.assign_role',
    'roles.assign_permissions'
  ]);
}

/** Explica el bloqueo documental sin alterar la guarda segura que reside en Supabase. */
export function motivoNoElegiblePersona(persona: AvailablePerson): string | null {
  if (persona.elegible) return null;
  const relaciones = persona.relaciones ?? [];
  if (!relaciones.includes('CLIENTE') && !relaciones.includes('TRABAJADOR')) {
    return 'No consta una relación vigente como cliente o trabajador.';
  }
  if (!persona.documentoActivo || !persona.tipoDocumento || !persona.numeroDocumento) {
    return 'Falta un documento principal activo. Complete la identidad en el expediente CRM o de Trabajadores.';
  }
  if (relaciones.includes('TRABAJADOR') && persona.contratoLaboral?.accesoLaboral === false) {
    const c=persona.contratoLaboral;
    if(c.estado==='PENDIENTE_INICIO') return 'El contrato laboral aún no inicia'+(c.fechaInicio?' (inicio: '+c.fechaInicio.split('-').reverse().join('/')+', hora de Perú)':'')+'. Podrás crear y activar su cuenta cuando entre en vigencia.';
    if(c.estado==='VENCIDO') return 'El contrato laboral está vencido. RRHH debe registrar una renovación vigente.';
    if(['SIN_CONTRATO','PENDIENTE_REGULARIZACION','TERMINADO'].includes(c.estado)) return 'No cuenta con un contrato laboral vigente. Solicita la revisión de RRHH.';
    return 'El estado laboral actual no permite habilitar una cuenta. Solicita la revisión de RRHH.';
  }
  if (relaciones.includes('CLIENTE') && !persona.documentoVerificado) {
    return 'Documento principal sin verificar. El asesor debe cotejarlo al revisar la compra.';
  }
  if (relaciones.includes('CLIENTE') && persona.contratoAprobado === false) {
    return 'Contrato pendiente de firma o aprobación formal por Gerencia. Aún no se puede crear usuario CLIENTE.';
  }
  return 'El documento o el estado de la persona no cumple los requisitos de acceso. Revise vigencia, formato y duplicados.';
}

export function personaTieneRelacionCuenta(persona: Pick<AvailablePerson,'relaciones'>): boolean {
  return (persona.relaciones??[]).some(r=>r==='TRABAJADOR'||r==='CLIENTE');
}

export function personaElegibleParaSeleccion(
  persona: Pick<AvailablePerson, 'elegible' | 'relaciones'>
): boolean {
  const relaciones = persona.relaciones ?? [];
  const relacionesValidas = relaciones.some((relacion) =>
    relacion === 'TRABAJADOR' || relacion === 'CLIENTE'
  );

  return persona.elegible && relacionesValidas;
}

export function evaluarRolesIniciales(
  relaciones: PersonaRelacion[] | undefined,
  seleccionados: string[],
  roles: SecurityRole[],
  puedeAsignarRolesProtegidos = false
): InitialRolePolicy {
  const tiene = (relacion: PersonaRelacion) => (relaciones ?? []).includes(relacion);
  const esTrabajador = tiene('TRABAJADOR');
  const esCliente = tiene('CLIENTE');
  const relacionesValidas = esTrabajador || esCliente;
  const rolesInternosDisponibles = roles.filter((rol) =>
    rol.activo &&
    (puedeAsignarRolesProtegidos || rol.asignableRrhh) &&
    rol.codigo.toUpperCase() !== CODIGO_ROL_CLIENTE
  );
  // El backend ya incluye CLIENTE en el catálogo autorizado a RRHH y Gerencia.
  // Es una excepción al indicador asignableRrhh, reservado a roles internos.
  const rolClienteDisponible = roles.some((rol) =>
    rol.codigo.toUpperCase() === CODIGO_ROL_CLIENTE && rol.activo
  );
  const rolesInternosSeleccionados = seleccionados.filter((codigo) =>
    codigo.toUpperCase() !== CODIGO_ROL_CLIENTE &&
    rolesInternosDisponibles.some((rol) => rol.codigo === codigo)
  );
  const codigosRolesEfectivos = [
    ...(esCliente ? [CODIGO_ROL_CLIENTE] : []),
    ...rolesInternosSeleccionados
  ];
  const rolesValidos = relacionesValidas &&
    (!esCliente || rolClienteDisponible) &&
    (!esTrabajador || esCliente || rolesInternosSeleccionados.length > 0);

  return {
    esTrabajador,
    esCliente,
    relacionesValidas,
    rolesInternosDisponibles,
    rolesInternosSeleccionados,
    rolClienteDisponible,
    codigosRolesEfectivos,
    rolesValidos
  };
}

export function correoPrincipalValido(correo: string | null | undefined): boolean {
  return Boolean(
    correo &&
    /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(correo.trim())
  );
}

export function debeMostrarAdvertenciaCorreoFaltante(
  personaSeleccionada: boolean,
  correo: string | null | undefined
): boolean {
  return personaSeleccionada && !correo;
}
