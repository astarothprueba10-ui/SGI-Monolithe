import { coreApi } from '../lib/apiClient';
import { supabase } from '../lib/supabase';
import { commercialMutation } from './commercialMfaService';
import type {CrmAdvisor} from './crmBackend';

export interface CommissionSettlement {
  id: string;
  code: string;
  saleCode: string;
  lotCode: string;
  lotId?:number;
  projectId?:number;
  projectName?:string;
  advisorName: string;
  modality: string;
  salePrice: number;
  rate: number;
  amount: number;
  status: string;
  contractCode: string;
  contractStatus: string;
  generatedAt: string;
  approvedAt?: string;
  participation?:number;
  currencyCode?:string;
  origin?:string|null;
  approvedBy?:string|null;
  blocked?:boolean;
  settlementId?:number|null;
  settlementStatus?:string|null;
  cancellationId?:number|null;
  cancellationStatus?:string|null;
  recoveryStatus?:string|null;
  cancellationReason?:string|null;
  cancelledBy?:string|null;
}

export interface ManagerialKpis {
  totalLotes: number;
  lotesDisponibles: number;
  lotesReservados: number;
  lotesVendidos: number;
  totalVentas: number;
  totalRecaudado: number;
  saldoCartera: number;
  comisionesGeneradas: number;
  comisionesAprobadas: number;
}

type CommissionRow = {
  id_comision: number;
  codigo_comision: string;
  codigo_venta: string;
  lote_codigo: string;
  id_lote?:number;
  id_proyecto?:number;
  proyecto_nombre?:string;
  asesor_nombre: string;
  modalidad: string;
  precio_venta: number | string;
  porcentaje_comision: number | string;
  monto_comision: number | string;
  estado_comision: string;
  contrato_codigo: string | null;
  contrato_estado: string | null;
  fecha_generacion: string | null;
  fecha_aprobacion: string | null;
  participacion?:number|string;
  moneda?:string;
  origen?:string|null;
  aprobado_por?:string|null;
  bloqueada?:boolean;
  id_liquidacion?:number|null;
  estado_liquidacion?:string|null;
  id_solicitud_anulacion?:number|null;
  estado_anulacion?:string|null;
  estado_recuperacion?:string|null;
  motivo_anulacion?:string|null;
  anulado_por?:string|null;
};

function mapSettlements(data:CommissionRow[]):CommissionSettlement[] {
  if(!Array.isArray(data))throw new Error('Respuesta de comisiones inválida.');
    return data.map((row) => ({
      id: String(row.id_comision),
      code: row.codigo_comision,
      saleCode: row.codigo_venta,
      lotCode: row.lote_codigo,
      lotId:row.id_lote,projectId:row.id_proyecto,projectName:row.proyecto_nombre,
      advisorName: row.asesor_nombre,
      modality: row.modalidad,
      salePrice: Number(row.precio_venta) || 0,
      rate: Number(row.porcentaje_comision) || 0,
      amount: Number(row.monto_comision) || 0,
      status: row.estado_comision,
      contractCode: row.contrato_codigo || 'Sin contrato',
      contractStatus: row.contrato_estado || 'Pendiente',
      generatedAt: row.fecha_generacion ? new Date(row.fecha_generacion).toLocaleDateString('es-PE') : '',
      participation: Number(row.participacion)||0,
      currencyCode: row.moneda,
      origin:row.origen,
      approvedBy:row.aprobado_por,
      blocked:row.bloqueada,
      settlementId:row.id_liquidacion,
      settlementStatus:row.estado_liquidacion,
      cancellationId:row.id_solicitud_anulacion,
      cancellationStatus:row.estado_anulacion,
      recoveryStatus:row.estado_recuperacion,
      cancellationReason:row.motivo_anulacion,
      cancelledBy:row.anulado_por,
      approvedAt: row.fecha_aprobacion ? new Date(row.fecha_aprobacion).toLocaleDateString('es-PE') : undefined
    }));
}
export const commissionsService = {
  async getResumen():Promise<{asesores:CrmAdvisor[];comisiones:CommissionSettlement[];descuentosPendientes:{moneda:string;monto:number}[]|null}> {
    const r=await coreApi.get<{asesores:CrmAdvisor[];comisiones:CommissionRow[];descuentosPendientes?:{moneda:string;monto:number}[]|null}>('/crm/asesores-fundamentos/resumen',{cache:'no-store'});
    if(!r||!Array.isArray(r.asesores)||!Array.isArray(r.comisiones))throw new Error('Respuesta de resumen inválida.');
    return {asesores:r.asesores,comisiones:mapSettlements(r.comisiones),descuentosPendientes:Array.isArray(r.descuentosPendientes)?r.descuentosPendientes:null};
  },
  // Autorizacion desde JWT en Core Service + comprobacion de permisos vigentes en BD.
  // No usa RPC de Supabase en el navegador para listar comisiones.
  async getSettlements(): Promise<CommissionSettlement[]> {
    const data = await coreApi.get<CommissionRow[]>('/crm/comisiones');
    return mapSettlements(data);
  },

  // El actor se toma exclusivamente del JWT, nunca de un ID predeterminado del frontend.
  async approveCommission(commissionId: number): Promise<{ success: boolean; mensaje: string }> {
    return commercialMutation<{success:boolean;mensaje:string}>(0,'ASESOR_APROBAR',`/crm/comisiones/${commissionId}/aprobar`,'POST',{idComision:commissionId});
  },

  // No se calcula ni se asigna un asesor desde el navegador. El motor de base de datos procesa ventas elegibles.
  async calculateCommission(_saleId: number, _advisorId: number) {
    throw new Error('El cálculo manual heredado está deshabilitado.');
  },

  async getManagerialKpis(): Promise<ManagerialKpis | null> {
    const { data, error } = await supabase.rpc('sp_obtener_kpis_gerenciales');
    if (error) {
      console.error('Error al consultar KPIs gerenciales:', error.message);
      return null;
    }
    return {
      totalLotes: Number(data.total_lotes) || 0,
      lotesDisponibles: Number(data.lotes_disponibles) || 0,
      lotesReservados: Number(data.lotes_reservados) || 0,
      lotesVendidos: Number(data.lotes_vendidos) || 0,
      totalVentas: Number(data.total_ventas) || 0,
      totalRecaudado: Number(data.total_recaudado) || 0,
      saldoCartera: Number(data.saldo_cartera) || 0,
      comisionesGeneradas: Number(data.comisiones_generadas) || 0,
      comisionesAprobadas: Number(data.comisiones_aprobadas) || 0
    };
  }
};
