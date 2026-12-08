package monolithe.core_service.service.financiamiento;

import java.util.UUID;
import monolithe.core_service.dto.PortalSolicitarAtencionPrepagoRequest;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@Service
public class AtencionPrepagoService {
    private final JdbcTemplate jdbc;
    private final JsonMapper mapper;

    public AtencionPrepagoService(JdbcTemplate jdbc, JsonMapper mapper) {
        this.jdbc = jdbc;
        this.mapper = mapper;
    }

    @Transactional
    public JsonNode solicitar(long actor, PortalSolicitarAtencionPrepagoRequest req) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1"
                + "(CAST(? AS bigint),CAST(? AS uuid),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric))::text",
                actor, req.idSolicitud(), req.idVenta(), req.modalidad().name(), req.montoReferencial());
    }

    @Transactional(readOnly = true)
    public JsonNode listarCliente(long actor) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_portal_prepago_listar_atenciones_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional(readOnly = true)
    public JsonNode operaciones(long actor) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional(readOnly = true)
    public JsonNode listarFinanzas(long actor) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional
    public JsonNode revisar(long actor, UUID solicitud, int version, String estado, String mensaje) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1"
                + "(CAST(? AS bigint),CAST(? AS uuid),CAST(? AS integer),CAST(? AS text),CAST(? AS text))::text",
                actor,solicitud,version,estado,mensaje);
    }

    @Transactional(readOnly = true)
    public JsonNode diagnostico(long actor) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(CAST(? AS bigint))::text",actor);
    }

    @Transactional(readOnly = true)
    public JsonNode regularizacion(long actor, long venta) {
        validarVenta(venta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,venta);
    }

    @Transactional
    public JsonNode verificarHistorico(long actor,long venta,long archivo,String tipo,java.math.BigDecimal tasa,String motivo) {
        validarVenta(venta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_verificar_historico_v1(?::bigint,?::bigint,?::bigint,?::text,?::numeric,?::text)::text",actor,venta,archivo,tipo,tasa,motivo);
    }
    @Transactional(readOnly = true)
    public JsonNode resumen(long actor, long venta) {
        validarVenta(venta);
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(CAST(? AS bigint),CAST(? AS bigint))::text",actor,venta);
    }

    private static void validarVenta(long venta) {
        if (venta<=0) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Venta inválida.");
    }

    @Transactional(readOnly = true)
    public JsonNode proyectar(long actor, monolithe.core_service.dto.PortalProyeccionPrepagoRequest req) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1"
                +"(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric))::text",
                actor,req.idVenta(),req.modalidad().name(),req.abonoCapital());
    }

    @Transactional(readOnly = true)
    public JsonNode historial(long actor,int pagina,int tamano,String busqueda) {
        return ejecutar("SELECT sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1"
                +"(CAST(? AS bigint),CAST(? AS integer),CAST(? AS integer),CAST(? AS text))::text",
                actor,pagina,tamano,busqueda);
    }

    private JsonNode ejecutar(String sql, Object... args) {
        try {
            String json = jdbc.queryForObject(sql,String.class,args);
            if (json == null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return mapper.readTree(json);
        } catch (DataAccessException ex) {
            throw traducir(ex);
        } catch (JacksonException ex) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Respuesta financiera inválida.",ex);
        }
    }

    private static ResponseStatusException traducir(DataAccessException ex) {
        String msg=String.valueOf(ex.getMostSpecificCause().getMessage());
        if (msg.contains("PORTAL_ACCESO_DENEGADO|") || msg.contains("PORTAL_VENTA_NO_AUTORIZADA|")
                || msg.contains("PREPAGO_DENEGADO|"))
            return new ResponseStatusException(HttpStatus.FORBIDDEN,"Operación no autorizada.",ex);
        if (msg.contains("PREPAGO_DATOS_INVALIDOS|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los datos de la solicitud.",ex);
        if (msg.contains("PREPAGO_NO_ENCONTRADO|"))
            return new ResponseStatusException(HttpStatus.NOT_FOUND,"Solicitud no disponible.",ex);
        if (msg.contains("PREPAGO_CONCILIACION|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,MensajeElegibilidadPrepago.describir(msg),ex);
        if (msg.contains("PREPAGO_NO_ELEGIBLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,MensajeElegibilidadPrepago.describir(msg),ex);
        if (msg.contains("PREPAGO_CONFLICTO|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,"Solicitud duplicada, desactualizada o financiamiento no elegible.",ex);
        return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No fue posible procesar la solicitud.",ex);
    }
}
