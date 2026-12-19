# Edit a curved motion path

Instead of moving elements in stiff straight lines, place stage endpoints and pull curve handles to guide text, images, or video clips along graceful arcs.

## Draw an arc across the stage

1. Select a single unlocked text, image, or video layer on the canvas and choose **Production → Motion Path & Easing…**.
2. Click **Add a Move** if the layer has no movement yet, or click **Add Move** to append a new leg onto an existing path.
3. Select the destination keyframe and drag endpoints A and B directly on the stage—their coordinates track the center point of the layer.
4. Change **Path Type** to **Curved**, then drag control handles 1 and 2 upward to bend the straight line between A and B into a smooth arch.
5. Click **Play Segment** or scrub the playhead to inspect the trajectory, fine-tune the arrival timestamp in **At**, and click **Done**.

## Connect multiple segments and insert mid-route points

Play through the entire path from start to finish to make sure the layer flows across every segment without abrupt jumps at the joins.

- To sculpt a specific spot mid-journey, move the playhead to that moment and click **Insert Here**, keeping at least 0.01 seconds between neighboring keyframes.
- Because adjacent segments share their connecting endpoint, dragging a shared point reshapes both sides—always play across both neighboring segments after moving a join.

## Check the clean stage view and undo safely

Turn off **Show Path** inside the window whenever you want to hide the guide lines and judge the clean stage picture. Keep in mind that this preview is muted and displays poster frames for video layers, and remember to extend the layer’s clip duration if any keyframe sits past the end of the clip.

> Click **Revert** to discard all changes made since opening the window or **Cancel** to exit without applying them; after clicking **Done**, a single `⌘Z` undoes the entire path edit.
