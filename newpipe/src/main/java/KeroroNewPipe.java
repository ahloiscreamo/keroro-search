// SPDX-License-Identifier: GPL-3.0-or-later
import java.io.IOException;
import java.util.Comparator;
import java.util.concurrent.TimeUnit;
import java.util.stream.Stream;

import static org.schabi.newpipe.extractor.stream.AudioTrackType.ORIGINAL;

import okhttp3.OkHttpClient;
import okhttp3.RequestBody;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.ServiceList;
import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException;
import org.schabi.newpipe.extractor.stream.AudioStream;
import org.schabi.newpipe.extractor.stream.DeliveryMethod;
import org.schabi.newpipe.extractor.stream.StreamType;
import org.schabi.newpipe.extractor.stream.VideoStream;

public final class KeroroNewPipe {
    private static final int MAX_RESOLUTION = 1080;

    public static void main(String[] args) {
        if (args.length < 1 || args.length > 2
                || (args.length == 2 && !args[1].matches("audio|1080|720|480|360|144"))) {
            System.err.println("Usage: keroro-newpipe YOUTUBE_URL [audio|1080|720|480|360|144]");
            System.exit(2);
        }

        try {
            NewPipe.init(new HttpDownloader());
            var extractor = ServiceList.YouTube.getStreamExtractor(args[0]);
            extractor.fetchPage();

            if (extractor.getStreamType() != StreamType.VIDEO_STREAM) {
                throw new IOException("Only regular YouTube videos are supported.");
            }

            var audio = extractor.getAudioStreams().stream()
                    .filter(KeroroNewPipe::isDirect)
                    .max(Comparator.<AudioStream, Boolean>comparing(stream -> stream.getAudioTrackType() == ORIGINAL)
                            .thenComparingInt(AudioStream::getAverageBitrate));
            if (args.length == 2 && args[1].equals("audio")) {
                System.out.println(audio.orElseThrow(
                        () -> new IOException("No direct audio stream was available.")).getContent());
                return;
            }

            int maxResolution = args.length == 2 ? Integer.parseInt(args[1]) : MAX_RESOLUTION;
            var combined = extractor.getVideoStreams().stream();
            var separate = audio.isPresent()
                    ? extractor.getVideoOnlyStreams().stream() : Stream.<VideoStream>empty();
            var video = Stream.concat(combined, separate)
                    .filter(KeroroNewPipe::isDirect)
                    .filter(stream -> resolution(stream) > 0 && resolution(stream) <= maxResolution)
                    .max(Comparator.comparingInt(KeroroNewPipe::resolution)
                            .thenComparingInt(VideoStream::getBitrate))
                    .orElseThrow(() -> new IOException("No direct video stream up to " + maxResolution + "p was available."));

            System.out.println(video.getContent());
            if (video.isVideoOnly()) {
                System.out.println(audio.orElseThrow().getContent());
            }
        } catch (Exception error) {
            System.err.println("NewPipeExtractor: " + error.getMessage());
            System.exit(1);
        }
    }

    private static boolean isDirect(org.schabi.newpipe.extractor.stream.Stream stream) {
        return stream.isUrl() && stream.getDeliveryMethod() == DeliveryMethod.PROGRESSIVE_HTTP
                && stream.getContent().startsWith("https://");
    }

    private static int resolution(VideoStream stream) {
        if (stream.getWidth() > 0 && stream.getHeight() > 0) {
            return Math.min(stream.getWidth(), stream.getHeight());
        }
        var resolution = stream.getResolution();
        return resolution != null && resolution.matches("[0-9]{2,4}p(?:[0-9]+)?")
                ? Integer.parseInt(resolution.substring(0, resolution.indexOf('p'))) : 0;
    }

    private static final class HttpDownloader extends Downloader {
        private final OkHttpClient client = new OkHttpClient.Builder()
                .callTimeout(15, TimeUnit.SECONDS)
                .build();

        @Override
        public Response execute(Request request) throws IOException, ReCaptchaException {
            var data = request.dataToSend();
            var builder = new okhttp3.Request.Builder()
                    .url(request.url())
                    .method(request.httpMethod(), data == null ? null : RequestBody.create(data));
            request.headers().forEach((name, values) ->
                    values.forEach(value -> builder.addHeader(name, value)));

            try (var response = client.newCall(builder.build()).execute()) {
                if (response.code() == 429) {
                    throw new ReCaptchaException("YouTube rate-limited the request.", request.url());
                }
                var body = response.body();
                return new Response(response.code(), response.message(),
                        response.headers().toMultimap(), body == null ? "" : body.string(),
                        response.request().url().toString());
            }
        }
    }
}
