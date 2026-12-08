package monolithe.core_service.service.financiamiento;

import java.util.UUID;
import monolithe.core_service.dto.FlujoPrepagoRequests.*;
import monolithe.core_service.dto.EnlaceCargaVoucherCuotaResponse;
import monolithe.core_service.service.CrmSeparacionStorageService;
import monolithe.core_service.client.SupabaseStorageClient;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.core.JacksonException;

@Service
public class FlujoPrepagoService {
 private static final String SCHEMA="SELECT sgi_finanzas_privado.";
 private final JdbcTemplate jdbc;
 private final JsonMapper mapper;
 private final CrmSeparacionStorageService carga;
 private final SupabaseStorageClient storage;
 @org.springframework.beans.factory.annotation.Value("${portal.cuentas.ensayo:false}")
 private boolean cuentasEnsayo;
 private void configurarEnsayo(){if(cuentasEnsayo)jdbc.queryForObject("SELECT set_config('sgi.portal_cuentas_ensayo','on',true)",String.class);}
 public FlujoPrepagoService(JdbcTemplate jdbc,JsonMapper mapper,CrmSeparacionStorageService carga,SupabaseStorageClient storage) {
  this.jdbc=jdbc;this.mapper=mapper;this.carga=carga;this.storage=storage;
 }
 @Transactional(readOnly=true)
 public JsonNode estado(long actor,long venta) {
  return ejecutar("sp_portal_prepago_flujo_estado_v1(?::bigint,?::bigint)",actor,venta);
 }
 @Transactional
 public JsonNode cotizar(long actor,Cotizar r) {
  return ejecutar("sp_portal_prepago_flujo_cotizar_v1(?::bigint,?::uuid,?::bigint,?::bigint,?::text,?::integer,?::numeric,?::date)",
    actor,r.idSolicitud(),r.idVenta(),r.idPlan(),r.modalidad().name(),r.cantidad(),r.monto(),r.fechaCorte());
 }
 @Transactional
 public JsonNode conformar(long actor,Conformar r) {
  return ejecutar("sp_portal_prepago_flujo_conformar_v1(?::bigint,?::uuid,?::numeric)",actor,r.idSolicitud(),r.monto());
 }
 @Transactional
 public JsonNode cancelar(long actor,Cancelar r) {
  return ejecutar("sp_portal_prepago_flujo_cancelar_v1(?::bigint,?::uuid)",actor,r.idSolicitud());
 }
 @Transactional
 public EnlaceCargaVoucherCuotaResponse preparar(long actor,Preparar r) {
  configurarEnsayo();
  JsonNode autorizacion=ejecutar("sp_portal_prepago_flujo_preparar_cuenta_v1(?::bigint,?::uuid,?::uuid,?::integer,?::date,?::text,?::numeric,?::text,?::text,?::bigint,?::bigint)",
   actor,r.idSolicitud(),r.idCarga(),r.idMetodoPago(),r.fechaOperacion(),r.numeroOperacion(),r.monto(),r.nombreArchivo(),r.tipoMime(),r.tamanioBytes(),r.idCuenta());
  return carga.firmarCargaPortal(autorizacion,r.tipoMime());
 }
 @Transactional
 public JsonNode registrar(long actor,Registrar r) {
  configurarEnsayo();
  return ejecutar("sp_portal_prepago_flujo_registrar_v1(?::bigint,?::uuid)",actor,r.idCarga());
 }
 @Transactional
 public JsonNode revisar(long actor,Revisar r) {
  if(r.decision()==Decision.APROBAR&&(r.idCuenta()==null||r.fechaOperacion()==null||r.numeroOperacion()==null||r.numeroOperacion().isBlank()||r.monto()==null))
   throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Verifique los datos bancarios.");
  if(r.decision()!=Decision.APROBAR&&(r.mensaje()==null||r.mensaje().isBlank()))
   throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Indique el motivo.");
  return ejecutar("sp_fin_prepago_flujo_revisar_v1(?::bigint,?::uuid,?::text,?::text,?::bigint,?::date,?::text,?::numeric)",
   actor,r.idCarga(),r.decision().name(),r.mensaje(),r.idCuenta(),r.fechaOperacion(),r.numeroOperacion(),r.monto());
 }
 public record Archivo(String url,String nombreArchivo,int expiresInSeconds) { }
 @Transactional(readOnly=true)
 public Archivo archivo(long actor,UUID id) {
  JsonNode r=ejecutar("sp_fin_prepago_flujo_archivo_v1(?::bigint,?::uuid)",actor,id);
  String bucket=r.path("bucket").asString(""),clave=r.path("claveArchivo").asString("");
  if(!"vouchers-ventas-private".equals(bucket)||!clave.matches("^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\.(pdf|jpg|png|webp)$"))
   throw new ResponseStatusException(HttpStatus.BAD_GATEWAY,"Referencia privada inválida.");
  return new Archivo(storage.generarUrlFirmada(bucket,clave,120),r.path("nombreArchivo").asString(""),120);
 }
 private JsonNode ejecutar(String procedimiento,Object... args) {
  try {
   String valor=jdbc.queryForObject(SCHEMA+procedimiento+"::text",String.class,args);
   if(valor==null)throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Respuesta financiera no disponible.");
   return mapper.readTree(valor);
  }catch(DataAccessException e){throw traducir(e);}
  catch(JacksonException e){throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Respuesta financiera inválida.",e);}
 }
 private static ResponseStatusException traducir(DataAccessException e) {
  String m=String.valueOf(e.getMostSpecificCause().getMessage());
  if(m.contains("PREPAGO_DENEGADO|")||m.contains("PORTAL_ACCESO_DENEGADO|")||m.contains("PORTAL_VENTA_NO_AUTORIZADA|"))return new ResponseStatusException(HttpStatus.FORBIDDEN,"Operación no autorizada.",e);
  if(m.contains("PREPAGO_EJECUCION_BLOQUEADA|")||m.contains("PREPAGO_POLITICA_NO_APROBADA|"))return new ResponseStatusException(HttpStatus.CONFLICT,"La operación monetaria aún no está habilitada.",e);
  if(m.contains("PREPAGO_NO_ENCONTRADO|"))return new ResponseStatusException(HttpStatus.NOT_FOUND,"Operación o archivo no disponible.",e);
  if(m.contains("CUENTA_NO_APTA|"))return new ResponseStatusException(HttpStatus.CONFLICT,"La cuenta receptora seleccionada no está disponible para este medio de pago. Actualice las cuentas y vuelva a intentarlo.",e);
  if(m.contains("PREPAGO_DATOS_INVALIDOS|"))return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los datos de la operación.",e);
  if(m.contains("PREPAGO_CONCILIACION|")||m.contains("PREPAGO_NO_ELEGIBLE|"))return new ResponseStatusException(HttpStatus.CONFLICT,"La conciliación o el recálculo no superaron los controles; no se aplicó dinero.",e);
  if(m.contains("PREPAGO_CONFLICTO|")||m.contains("PREPAGO_ARCHIVO_NO_EXISTE|"))return new ResponseStatusException(HttpStatus.CONFLICT,"La propuesta o el comprobante cambió, está duplicado o requiere revisión.",e);
  return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo completar la operación.",e);
 }
}
