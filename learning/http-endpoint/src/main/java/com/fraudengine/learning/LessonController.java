package com.fraudengine.learning;

import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import org.springframework.http.MediaType;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** First exercise: HTTP input, validation, and a fixed response without external services. */
@RestController
public class LessonController {
    @GetMapping(value = "/learning/lesson", produces = MediaType.APPLICATION_JSON_VALUE)
    public LessonResponse lesson(
            @RequestParam(defaultValue = "1") @Min(1) @Max(1) int lesson) {
        // Only lesson 1 exists. Spring validates the input before this method runs.
        return new LessonResponse(1, "Spring MVC", "Your first read-only endpoint works.");
    }
}
