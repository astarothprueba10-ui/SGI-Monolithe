package monolithe.core_service.controller;

import java.time.OffsetDateTime;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.DataAccessException;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.format.annotation.DateTimeFormat;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/** Indicadores agregados, sin permitir que el cliente elija el ID del actor. */
@RestController
@RequestMapping("/api/core/dashboard")
@RequiredArgsConstructor
public class DashboardController {
    private final JdbcTemplate jdbc;
    private final JsonMapper mapper;

    @GetMapping("/comercial")
    @PreAuthorize("hasAuthority('dashboard.view')")
    public ResponseEntity<JsonNode> comercial(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam String rol,
            @RequestParam @DateTimeFormat(iso=DateTimeFormat.ISO.DATE_TIME) OffsetDateTime desde,
            @RequestParam @DateTimeFormat(iso=DateTimeFormat.ISO.DATE_TIME) OffsetDateTime hastaExclusivo,
            @RequestParam(required=false) Long idProyecto) {
        long actor=AsesoresFundamentosController.actor(jwt);
        try {
            String resultado=jdbc.queryForObject(
                "SELECT sgi_dashboard_privado.comercial_v1(CAST(? AS bigint),CAST(? AS text),CAST(? AS timestamptz),CAST(? AS timestamptz),CAST(? AS bigint))::text",
                String.class,actor,rol,desde,hastaExclusivo,idProyecto);
            if(resultado==null)throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No hay respuesta del dashboard.");
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(mapper.readTree(resultado));
        } catch(DataAccessException ex) {
            String m=ex.getMostSpecificCause().getMessage();
            if(m!=null&&m.contains("DASHBOARD_DENEGADO|"))throw new ResponseStatusException(HttpStatus.FORBIDDEN,"No tiene autorización para este dashboard.");
            if(m!=null&&m.contains("DASHBOARD_INVALIDO|"))throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Revise el periodo y el proyecto.");
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE,"No fue posible consultar los indicadores comerciales.");
        }
    }
}
