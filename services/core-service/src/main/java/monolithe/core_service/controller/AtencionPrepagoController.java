package monolithe.core_service.controller;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;
import java.util.UUID;
import monolithe.core_service.dto.PortalSolicitarAtencionPrepagoRequest;
import monolithe.core_service.service.financiamiento.AtencionPrepagoService;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;

@RestController
@RequestMapping("/api/core")
public class AtencionPrepagoController {
    private final AtencionPrepagoService service;

    public AtencionPrepagoController(AtencionPrepagoService service) { this.service=service; }

    public record Revision(@NotNull @Positive Integer versionRevision,
            @NotNull Estado estado, @Size(max=500) String mensaje) { }
    public enum Estado { EN_REVISION, REQUIERE_INFORMACION, ATENDIDA, CANCELADA }

    @PostMapping("/portal-cliente/prepagos/atenciones")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> solicitar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody PortalSolicitarAtencionPrepagoRequest req) {
        return respuesta(service.solicitar(actor(jwt),req));
    }

    @GetMapping("/portal-cliente/prepagos/atenciones")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> propias(@AuthenticationPrincipal Jwt jwt) {
        return respuesta(service.listarCliente(actor(jwt)));
    }

    @GetMapping("/finanzas/prepagos/operaciones")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> operaciones(@AuthenticationPrincipal Jwt jwt) {
        return respuesta(service.operaciones(actor(jwt)));
    }

    @GetMapping("/finanzas/prepagos/atenciones")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> bandeja(@AuthenticationPrincipal Jwt jwt) {
        return respuesta(service.listarFinanzas(actor(jwt)));
    }

    @PatchMapping("/finanzas/prepagos/atenciones/{idSolicitud}")
    @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
    public ResponseEntity<JsonNode> revisar(@AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID idSolicitud,@Valid @RequestBody Revision req) {
        return respuesta(service.revisar(actor(jwt),idSolicitud,req.versionRevision(),req.estado().name(),req.mensaje()));
    }

    @GetMapping("/finanzas/prepagos/diagnostico")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> diagnostico(@AuthenticationPrincipal Jwt jwt) {
        return respuesta(service.diagnostico(actor(jwt)));
    }

    @GetMapping("/finanzas/prepagos/ventas/{idVenta}/regularizacion")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> regularizacion(@AuthenticationPrincipal Jwt jwt,@PathVariable long idVenta) {
        return respuesta(service.regularizacion(actor(jwt),idVenta));
    }

    public record VerificarHistorico(@NotNull @Positive Long idArchivo,@NotNull @Size(max=3) String tipoTasa,@NotNull java.math.BigDecimal tasaAnualPct,@NotNull @Size(min=12,max=500) String motivo) {}
    @PostMapping("/finanzas/prepagos/ventas/{idVenta}/verificar-condiciones")
    @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit') and hasAuthority('financing.configure')")
    public ResponseEntity<JsonNode> verificarHistorico(@AuthenticationPrincipal Jwt jwt,@PathVariable long idVenta,@Valid @RequestBody VerificarHistorico r) {
        return respuesta(service.verificarHistorico(actor(jwt),idVenta,r.idArchivo(),r.tipoTasa(),r.tasaAnualPct(),r.motivo()));
    }
    @GetMapping("/finanzas/prepagos/ventas/{idVenta}/resumen")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> resumen(@AuthenticationPrincipal Jwt jwt,@PathVariable long idVenta) {
        return respuesta(service.resumen(actor(jwt),idVenta));
    }

    @PostMapping("/backoffice/prepagos/proyectar")
    @PreAuthorize("hasAuthority('finance.view') or hasAuthority('sales.view')")
    public ResponseEntity<JsonNode> proyectar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody monolithe.core_service.dto.PortalProyeccionPrepagoRequest req) {
        return respuesta(service.proyectar(actor(jwt),req));
    }

    @GetMapping("/finanzas/prepagos/historial")
    @PreAuthorize("hasAuthority('finance.view')")
    public ResponseEntity<JsonNode> historial(@AuthenticationPrincipal Jwt jwt,
            @RequestParam(defaultValue="1") int pagina,@RequestParam(defaultValue="20") int tamano,
            @RequestParam(defaultValue="") String busqueda) {
        return respuesta(service.historial(actor(jwt),pagina,tamano,busqueda));
    }

    private static ResponseEntity<JsonNode> respuesta(JsonNode json) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(json);
    }

    private static long actor(Jwt jwt) {
        try {
            long id=Long.parseLong(jwt==null?null:jwt.getSubject());
            if(id<=0) throw new NumberFormatException();
            return id;
        } catch(NumberFormatException ex) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Sesión inválida.");
        }
    }
}
