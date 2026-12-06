package monolithe.core_service.service.financiamiento;

import monolithe.core_service.dto.PortalProyeccionPrepagoRequest;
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
public class ProyeccionFechaPrepagoService {
    private final JdbcTemplate jdbc;
    private final JsonMapper mapper;

    public ProyeccionFechaPrepagoService(JdbcTemplate jdbc, JsonMapper mapper) {
        this.jdbc=jdbc;
        this.mapper=mapper;
    }

    @Transactional(readOnly=true)
    public JsonNode proyectar(long actor, PortalProyeccionPrepagoRequest req) {
        try {
            String json=jdbc.queryForObject("SELECT sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1"
                    + "(CAST(? AS bigint),CAST(? AS bigint),CAST(? AS text),CAST(? AS numeric))::text",
                    String.class,actor,req.idVenta(),req.modalidad().name(),req.abonoCapital());
            if(json==null) throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE);
            return mapper.readTree(json);
        } catch(DataAccessException ex) {
            throw traducir(ex);
        } catch(JacksonException ex) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"Respuesta financiera inválida.",ex);
        }
    }

    private static ResponseStatusException traducir(DataAccessException ex) {
        String msg=String.valueOf(ex.getMostSpecificCause().getMessage());
        if(msg.contains("PORTAL_ACCESO_DENEGADO|") || msg.contains("PORTAL_VENTA_NO_AUTORIZADA|"))
            return new ResponseStatusException(HttpStatus.FORBIDDEN,"Operación no autorizada.",ex);
        if(msg.contains("PREPAGO_DATOS_INVALIDOS|"))
            return new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise los datos de la proyección.",ex);
        if(msg.contains("PREPAGO_CONCILIACION|") || msg.contains("PREPAGO_NO_ELEGIBLE|"))
            return new ResponseStatusException(HttpStatus.CONFLICT,MensajeElegibilidadPrepago.describir(msg),ex);
        return new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No se pudo consultar el financiamiento.",ex);
    }
}
