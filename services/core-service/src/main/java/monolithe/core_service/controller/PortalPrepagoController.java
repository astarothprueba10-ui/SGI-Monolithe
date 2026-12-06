package monolithe.core_service.controller;

import jakarta.validation.Valid;
import monolithe.core_service.dto.PortalSimularPrepagoRequest;
import monolithe.core_service.service.financiamiento.PortalPrepagoService;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;

@RestController
@RequestMapping("/api/core/portal-cliente/prepagos")
public class PortalPrepagoController {
    private final PortalPrepagoService service;

    public PortalPrepagoController(PortalPrepagoService service) { this.service = service; }

    @PostMapping("/simular")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<PortalPrepagoService.Proyeccion> simular(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody PortalSimularPrepagoRequest req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.simular(actor(jwt), req));
    }

    private static long actor(Jwt jwt) {
        try {
            long id = Long.parseLong(jwt == null ? null : jwt.getSubject());
            if (id <= 0) throw new NumberFormatException();
            return id;
        } catch (NumberFormatException ex) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Sesión inválida.");
        }
    }
}
