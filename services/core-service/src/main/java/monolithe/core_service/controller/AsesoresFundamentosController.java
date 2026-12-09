package monolithe.core_service.controller;

import java.math.BigDecimal;
import java.time.LocalDate;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import monolithe.core_service.service.AsesoresFundamentosService;
import tools.jackson.databind.JsonNode;

/** Las condiciones económicas no se exponen al portal cliente ni por RPC del navegador. */
@RestController
@RequestMapping("/api/core/crm/asesores-fundamentos")
@RequiredArgsConstructor
public class AsesoresFundamentosController {
    private final AsesoresFundamentosService servicio;
    public record Tasas(@NotNull LocalDate desde,
        @NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaContado,
        @NotNull @DecimalMin("0") @DecimalMax("100") @Digits(integer=3,fraction=4) BigDecimal tasaFinanciada,
        @NotBlank @Size(min=5,max=500) String motivo) {}
    public record Laboral(@NotNull LocalDate desde,
        @NotNull @DecimalMin("0.01") @Digits(integer=12,fraction=2) BigDecimal sueldo,
        @NotNull @Positive Integer idMoneda,@NotNull @Positive Long idHorario,
        @NotBlank @Size(min=5,max=500) String motivo) {}
    public record AltaExterna(@NotNull @Positive Long idPersona,
        @NotBlank @Size(max=300) String nombre,@NotBlank @Size(min=5,max=500) String motivo) {}

    @GetMapping
    @PreAuthorize("hasAuthority('advisors.conditions_view')")
    public ResponseEntity<JsonNode> listar(@AuthenticationPrincipal Jwt jwt) {
        return privada(servicio.listar(actor(jwt)));
    }
    @PostMapping("/politicas")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> politica(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody Tasas r) {
        return privada(servicio.politica(actor(jwt),r.desde(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    @PostMapping("/{id}/laboral")
    @PreAuthorize("hasAuthority('advisors.labor_configure')")
    public ResponseEntity<JsonNode> laboral(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody Laboral r) {
        return privada(servicio.laboral(actor(jwt),id,r.desde(),r.sueldo(),r.idMoneda(),r.idHorario(),r.motivo()));
    }
    @PostMapping("/externos")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> externo(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody AltaExterna r) {
        return privada(servicio.altaExterna(actor(jwt),r.idPersona(),r.nombre(),r.motivo()));
    }
    @PostMapping("/{id}/externo")
    @PreAuthorize("hasAuthority('advisors.commercial_configure')")
    public ResponseEntity<JsonNode> tasasExternas(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id,@Valid @RequestBody Tasas r) {
        return privada(servicio.externo(actor(jwt),id,r.desde(),r.tasaContado(),r.tasaFinanciada(),r.motivo()));
    }
    private static ResponseEntity<JsonNode> privada(JsonNode resultado){
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(resultado);
    }
    static long actor(Jwt jwt) {
        try {
            if(jwt==null)throw new NumberFormatException();
            long id=Long.parseLong(jwt.getSubject());
            if(id<=0)throw new NumberFormatException();
            return id;
        } catch(NumberFormatException ex){throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"Identidad de usuario inválida.");}
    }
}
