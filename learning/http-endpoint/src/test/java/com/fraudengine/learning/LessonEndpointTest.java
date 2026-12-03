package com.fraudengine.learning;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;

import static org.assertj.core.api.Assertions.assertThat;

/** Real HTTP checks exercise request binding, MVC validation, and JSON serialization together. */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
class LessonEndpointTest {
    @Autowired
    private TestRestTemplate http;

    @ParameterizedTest
    @ValueSource(strings = {"/learning/lesson", "/learning/lesson?lesson=1"})
    void returnsFixedJson(String path) {
        var response = http.getForEntity(path, LessonResponse.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(response.getHeaders().getContentType()).isNotNull();
        assertThat(response.getHeaders().getContentType().isCompatibleWith(MediaType.APPLICATION_JSON))
                .isTrue();
        assertThat(response.getBody()).isEqualTo(
                new LessonResponse(1, "Spring MVC", "Your first read-only endpoint works."));
    }

    @ParameterizedTest
    @ValueSource(strings = {"0", "2", "abc"})
    void invalidLessonReturnsBadRequest(String lesson) {
        var response = http.getForEntity("/learning/lesson?lesson=" + lesson, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.BAD_REQUEST);
    }

    @Test
    void postIsNotAllowed() {
        var response = http.postForEntity("/learning/lesson", null, String.class);

        assertThat(response.getStatusCode()).isEqualTo(HttpStatus.METHOD_NOT_ALLOWED);
    }
}
